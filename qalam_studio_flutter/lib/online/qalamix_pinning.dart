/// Certificate pinning for the Qalamix API (M-03, Dec 2026).
///
/// The app used to trust any system CA, so a user-installed CA (or a
/// compromised one) could MITM the API. All API traffic now goes
/// through an [HttpClient] whose trust store contains ONLY the
/// Let's Encrypt CA certificates below — nothing else is trusted —
/// plus an SPKI check in [qalamixValidateCertificate] as a second
/// layer. Both layers fail closed: a mismatch rejects the
/// connection, it is never silently allowed.
///
/// ## What is pinned (verified live 4 Dec 2026)
///
/// The servers currently serve ECDSA leaves issued by Let's
/// Encrypt's YE intermediates, chaining up to ISRG Root X2:
///
///   leaf (api.traceverisys.com, YE2) -> YE2 -> Root YE -> ISRG Root X2
///   leaf (qalamix.app, YE1)          -> YE1 -> Root YE -> ISRG Root X2
///
/// The trust store therefore holds: YE1, YE2, Root YE, ISRG Root X2
/// — and, as a hedge for a future RSA-issued renewal, ISRG Root X1
/// plus R10/R11 (Let's Encrypt's current RSA intermediates). All
/// seven are public Let's Encrypt production certificates, fetched
/// from the live chain (AIA) and letsencrypt.org on 4 Dec 2026.
///
/// NOTE: an earlier note said to pin R10/R11 + ISRG Root X1. The
/// live chain does not use R10/R11 at all — it uses YE1/YE2 under
/// Root YE / ISRG Root X2. Pinning only R10/R11 would have broken
/// the app on day one. The pins below match what the servers
/// actually serve.
///
/// ## Rotation / expiry — read this before touching the pins
///
/// * Leaf certificates renew every ~60-90 days (current leaves
///   expire 3 Mar 2027). Leaf renewal does NOT break the app: the
///   trust store pins the CAs, not the leaf. The two leaf SPKI
///   pins in [_pinnedSpkiHashes] are only used by the
///   badCertificateCallback second layer (see below).
/// * YE1/YE2 expire 2 Sep 2028; Root YE expires 2 Sep 2032; ISRG
///   Root X2 expires 17 Sep 2040; ISRG Root X1 expires 4 Jun 2035;
///   R10/R11 expire 12 Mar 2027. If Let's Encrypt retires YE1/YE2
///   for a new intermediate under the same Root YE, the pinned
///   Root YE still validates the new chain — no app update needed.
///   A move to a different CA entirely WILL break API calls until
///   the pins are updated and a new APK ships. That is the
///   deliberate fail-closed trade-off of pinning.
/// * When the pins are updated, re-verify them against the live
///   chain with openssl (`s_client -showcerts`, then SPKI
///   `openssl x509 -pubkey | openssl pkey -pubin -outform DER |
///   openssl dgst -sha256 -binary | base64`) before shipping.
///
/// ## How the two layers work
///
/// 1. Restricted trust store: `SecurityContext(withTrustedRoots:
///    false)` + only the PEMs below. Platform chain validation
///    then only succeeds for chains ending at one of these CAs —
///    a MITM certificate from any other CA fails, even if it is in
///    the device's system store. Verified 4 Dec 2026 with a
///    pinned-only TLS handshake to both hosts (no system roots).
/// 2. SPKI callback: Dart calls [HttpClient.badCertificateCallback]
///    only when platform validation has already failed, so this
///    layer can only ever rescue or reject — it cannot weaken
///    layer 1. It computes the presented certificate's SPKI
///    SHA-256 and accepts it only if it is in the pinned set
///    (current leaves + the seven CAs). Anything else is rejected.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

// ---------------------------------------------------------------------------
// Pinned CA certificates (PEM). Public data — these are Let's Encrypt's
// published production CAs, not secrets.
// ---------------------------------------------------------------------------

/// Let's Encrypt YE1 intermediate (issues the qalamix.app leaf).
/// Sep 2025 – Sep 2028. SPKI brzvtCELCIZUo4sD/qPX0ccRtPsd3DY6RfmxpOU9oB4=
const String _ye1Pem = '''
-----BEGIN CERTIFICATE-----
MIICizCCAhGgAwIBAgIQXd1w3TH4AchcGGp6BLgK/jAKBggqhkjOPQQDAzAuMQsw
CQYDVQQGEwJVUzENMAsGA1UEChMESVNSRzEQMA4GA1UEAxMHUm9vdCBZRTAeFw0y
NTA5MDMwMDAwMDBaFw0yODA5MDIyMzU5NTlaMDMxCzAJBgNVBAYTAlVTMRYwFAYD
VQQKEw1MZXQncyBFbmNyeXB0MQwwCgYDVQQDEwNZRTEwdjAQBgcqhkjOPQIBBgUr
gQQAIgNiAAQHZVB1/mimla2hfSurylScjPMZaOJXLz/NnAc2sylm8WDyhU9Ccp+z
ASQi5vSwGGJjSGklkD9fdPR8GpyDIOIjCEfrnbt/v+ZSEPLLEGbaM6EccDbN7p9x
teIm2Avf+ryjge4wgeswDgYDVR0PAQH/BAQDAgGGMBMGA1UdJQQMMAoGCCsGAQUF
BwMBMBIGA1UdEwEB/wQIMAYBAf8CAQAwHQYDVR0OBBYEFLsgykcL/tflnPmPCSqj
jDdFsbzYMB8GA1UdIwQYMBaAFKPIJlqOoUzQNWP8myPIOq5W809WMDIGCCsGAQUF
BwEBBCYwJDAiBggrBgEFBQcwAoYWaHR0cDovL3llLmkubGVuY3Iub3JnLzATBgNV
HSAEDDAKMAgGBmeBDAECATAnBgNVHR8EIDAeMBygGqAYhhZodHRwOi8veWUuYy5s
ZW5jci5vcmcvMAoGCCqGSM49BAMDA2gAMGUCMQDgjUEahFT/h3DRakqiPZpLvPgf
Zwkt6K2EOMmh1nvEzl83eMLYcod4GCl3b0J1Nn0CMBNYmEQJb4CEG5WoOe7aRn/L
VKu6saHmHEynI7ysIPd8zQsK1HdmhlHKlw9Z5GpGvA==
-----END CERTIFICATE-----
''';

/// Let's Encrypt YE2 intermediate (issues the api.traceverisys.com leaf).
/// Sep 2025 – Sep 2028. SPKI s/tdAOmUzd8syaTuqfgGvFcn6DzA5Cmb+Vby1ST+U3Y=
const String _ye2Pem = '''
-----BEGIN CERTIFICATE-----
MIICjDCCAhGgAwIBAgIQTfOxXdbAeExQfNN7WObxFTAKBggqhkjOPQQDAzAuMQsw
CQYDVQQGEwJVUzENMAsGA1UEChMESVNSRzEQMA4GA1UEAxMHUm9vdCBZRTAeFw0y
NTA5MDMwMDAwMDBaFw0yODA5MDIyMzU5NTlaMDMxCzAJBgNVBAYTAlVTMRYwFAYD
VQQKEw1MZXQncyBFbmNyeXB0MQwwCgYDVQQDEwNZRTIwdjAQBgcqhkjOPQIBBgUr
gQQAIgNiAARxmrQzkdbEEL3MqXt3dJQttYc47axkdDTHud5TPqM2z5uSD5cmk0Wr
HlWXvnlvqBLqiB34kluxIbmMyAiq3/YD6e80/vV259K8XQIdjFXloYOa0mIU71f7
HQ09PvYDlw+jge4wgeswDgYDVR0PAQH/BAQDAgGGMBMGA1UdJQQMMAoGCCsGAQUF
BwMBMBIGA1UdEwEB/wQIMAYBAf8CAQAwHQYDVR0OBBYEFLlZ8o7PIvCG0zdI/3YU
GLqC2FWHMB8GA1UdIwQYMBaAFKPIJlqOoUzQNWP8myPIOq5W809WMDIGCCsGAQUF
BwEBBCYwJDAiBggrBgEFBQcwAoYWaHR0cDovL3llLmkubGVuY3Iub3JnLzATBgNV
HSAEDDAKMAgGBmeBDAECATAnBgNVHR8EIDAeMBygGqAYhhZodHRwOi8veWUuYy5s
ZW5jci5vcmcvMAoGCCqGSM49BAMDA2kAMGYCMQDIcnw5dcZLN9ffynXnnkLD/itS
JEycJPb3sRkzeqBowup7vOsAwaqoCnNn/jh9wycCMQCJM6CPlaOC4pQYYbJtVPYb
DKrIb2EKk5NpOpE6/XttQYZV/3gilB9l+Cc/DOVwmyg=
-----END CERTIFICATE-----
''';

/// ISRG "Root YE" (issues YE1/YE2; itself issued by ISRG Root X2).
/// May 2026 – Sep 2032. SPKI sCkq5UWXjg+7mKu9lMhhYF5bGLsy7VI/UNW3tccdR7w=
const String _rootYePem = '''
-----BEGIN CERTIFICATE-----
MIICpjCCAiugAwIBAgIRAIchZfw0tuX7qK3Vs3BftTowCgYIKoZIzj0EAwMwTzEL
MAkGA1UEBhMCVVMxKTAnBgNVBAoTIEludGVybmV0IFNlY3VyaXR5IFJlc2VhcmNo
IEdyb3VwMRUwEwYDVQQDEwxJU1JHIFJvb3QgWDIwHhcNMjYwNTEzMDAwMDAwWhcN
MzIwOTAyMjM1OTU5WjAuMQswCQYDVQQGEwJVUzENMAsGA1UEChMESVNSRzEQMA4G
A1UEAxMHUm9vdCBZRTB2MBAGByqGSM49AgEGBSuBBAAiA2IABDwS/6vhrcVqcbBo
+wgdI3fwn9x7DNJJOY/lTOti0vkwuRN87RhEhTH17E7XyFjWsPYhIPt/wzOqxTd2
b+4ZJNy9ID04YywF9U5zasDVyGSNErVNtz8uSGh5izW87j77GaOB6zCB6DAOBgNV
HQ8BAf8EBAMCAQYwEwYDVR0lBAwwCgYIKwYBBQUHAwEwDwYDVR0TAQH/BAUwAwEB
/zAdBgNVHQ4EFgQUo8gmWo6hTNA1Y/ybI8g6rlbzT1YwHwYDVR0jBBgwFoAUfEKW
rt5LSDv6kviejM9ti6lyN5UwMgYIKwYBBQUHAQEEJjAkMCIGCCsGAQUFBzAChhZo
dHRwOi8veDIuaS5sZW5jci5vcmcvMBMGA1UdIAQMMAowCAYGZ4EMAQIBMCcGA1Ud
HwQgMB4wHKAaoBiGFmh0dHA6Ly94Mi5jLmxlbmNyLm9yZy8wCgYIKoZIzj0EAwMD
aQAwZgIxAMU19WCtmxVND8UHBZRoma49Z7jPs64Dma0eTu1OChVbB/2J7GV3nvYK
Ax54uk1G9QIxAO0miLVJu8PLNiXXXkiE/gsK3CTRTF/aeo4bMX42Zw40csRU6AC2
6hSW1/IWaas6dg==
-----END CERTIFICATE-----
''';

/// ISRG Root X2 (self-signed root of the current ECDSA chain).
/// Sep 2020 – Sep 2040. SPKI diGVwiVYbubAI3RW4hB9xU8e/CH2GnkuvVFZE8zmgzI=
const String _isrgRootX2Pem = '''
-----BEGIN CERTIFICATE-----
MIICGzCCAaGgAwIBAgIQQdKd0XLq7qeAwSxs6S+HUjAKBggqhkjOPQQDAzBPMQsw
CQYDVQQGEwJVUzEpMCcGA1UEChMgSW50ZXJuZXQgU2VjdXJpdHkgUmVzZWFyY2gg
R3JvdXAxFTATBgNVBAMTDElTUkcgUm9vdCBYMjAeFw0yMDA5MDQwMDAwMDBaFw00
MDA5MTcxNjAwMDBaME8xCzAJBgNVBAYTAlVTMSkwJwYDVQQKEyBJbnRlcm5ldCBT
ZWN1cml0eSBSZXNlYXJjaCBHcm91cDEVMBMGA1UEAxMMSVNSRyBSb290IFgyMHYw
EAYHKoZIzj0CAQYFK4EEACIDYgAEzZvVn4CDCuwJSvMWSj5cz3es3mcFDR0HttwW
+1qLFNvicWDEukWVEYmO6gbf9yoWHKS5xcUy4APgHoIYOIvXRdgKam7mAHf7AlF9
ItgKbppbd9/w+kHsOdx1ymgHDB/qo0IwQDAOBgNVHQ8BAf8EBAMCAQYwDwYDVR0T
AQH/BAUwAwEB/zAdBgNVHQ4EFgQUfEKWrt5LSDv6kviejM9ti6lyN5UwCgYIKoZI
zj0EAwMDaAAwZQIwe3lORlCEwkSHRhtFcP9Ymd70/aTSVaYgLXTWNLxBo1BfASdW
tL4ndQavEi51mI38AjEAi/V3bNTIZargCyzuFJ0nN6T5U6VR5CmD1/iQMVtCnwr1
/q4AaOeMSQ+2b1tbFfLn
-----END CERTIFICATE-----
''';

/// ISRG Root X1 (self-signed root of Let's Encrypt's RSA chain;
/// hedge for a future RSA-issued renewal).
/// Jun 2015 – Jun 2035. SPKI C5+lpZ7tcVwmwQIMcRtPbsQtWLABXhQzejna0wHFr8M=
const String _isrgRootX1Pem = '''
-----BEGIN CERTIFICATE-----
MIIFazCCA1OgAwIBAgIRAIIQz7DSQONZRGPgu2OCiwAwDQYJKoZIhvcNAQELBQAw
TzELMAkGA1UEBhMCVVMxKTAnBgNVBAoTIEludGVybmV0IFNlY3VyaXR5IFJlc2Vh
cmNoIEdyb3VwMRUwEwYDVQQDEwxJU1JHIFJvb3QgWDEwHhcNMTUwNjA0MTEwNDM4
WhcNMzUwNjA0MTEwNDM4WjBPMQswCQYDVQQGEwJVUzEpMCcGA1UEChMgSW50ZXJu
ZXQgU2VjdXJpdHkgUmVzZWFyY2ggR3JvdXAxFTATBgNVBAMTDElTUkcgUm9vdCBY
MTCCAiIwDQYJKoZIhvcNAQEBBQADggIPADCCAgoCggIBAK3oJHP0FDfzm54rVygc
h77ct984kIxuPOZXoHj3dcKi/vVqbvYATyjb3miGbESTtrFj/RQSa78f0uoxmyF+
0TM8ukj13Xnfs7j/EvEhmkvBioZxaUpmZmyPfjxwv60pIgbz5MDmgK7iS4+3mX6U
A5/TR5d8mUgjU+g4rk8Kb4Mu0UlXjIB0ttov0DiNewNwIRt18jA8+o+u3dpjq+sW
T8KOEUt+zwvo/7V3LvSye0rgTBIlDHCNAymg4VMk7BPZ7hm/ELNKjD+Jo2FR3qyH
B5T0Y3HsLuJvW5iB4YlcNHlsdu87kGJ55tukmi8mxdAQ4Q7e2RCOFvu396j3x+UC
B5iPNgiV5+I3lg02dZ77DnKxHZu8A/lJBdiB3QW0KtZB6awBdpUKD9jf1b0SHzUv
KBds0pjBqAlkd25HN7rOrFleaJ1/ctaJxQZBKT5ZPt0m9STJEadao0xAH0ahmbWn
OlFuhjuefXKnEgV4We0+UXgVCwOPjdAvBbI+e0ocS3MFEvzG6uBQE3xDk3SzynTn
jh8BCNAw1FtxNrQHusEwMFxIt4I7mKZ9YIqioymCzLq9gwQbooMDQaHWBfEbwrbw
qHyGO0aoSCqI3Haadr8faqU9GY/rOPNk3sgrDQoo//fb4hVC1CLQJ13hef4Y53CI
rU7m2Ys6xt0nUW7/vGT1M0NPAgMBAAGjQjBAMA4GA1UdDwEB/wQEAwIBBjAPBgNV
HRMBAf8EBTADAQH/MB0GA1UdDgQWBBR5tFnme7bl5AFzgAiIyBpY9umbbjANBgkq
hkiG9w0BAQsFAAOCAgEAVR9YqbyyqFDQDLHYGmkgJykIrGF1XIpu+ILlaS/V9lZL
ubhzEFnTIZd+50xx+7LSYK05qAvqFyFWhfFQDlnrzuBZ6brJFe+GnY+EgPbk6ZGQ
3BebYhtF8GaV0nxvwuo77x/Py9auJ/GpsMiu/X1+mvoiBOv/2X/qkSsisRcOj/KK
NFtY2PwByVS5uCbMiogziUwthDyC3+6WVwW6LLv3xLfHTjuCvjHIInNzktHCgKQ5
ORAzI4JMPJ+GslWYHb4phowim57iaztXOoJwTdwJx4nLCgdNbOhdjsnvzqvHu7Ur
TkXWStAmzOVyyghqpZXjFaH3pO3JLF+l+/+sKAIuvtd7u+Nxe5AW0wdeRlN8NwdC
jNPElpzVmbUq4JUagEiuTDkHzsxHpFKVK7q4+63SM1N95R1NbdWhscdCb+ZAJzVc
oyi3B43njTOQ5yOf+1CceWxG1bQVs5ZufpsMljq4Ui0/1lvh+wjChP4kqKOJ2qxq
4RgqsahDYVvTH9w7jXbyLeiNdd8XM2w9U/t7y0Ff/9yi0GE44Za4rF2LN9d11TPA
mRGunUHBcnWEvgJBQl9nJEiU0Zsnvgc/ubhPgXRR4Xq37Z0j4r7g1SgEEzwxA57d
emyPxgcYxn/eR44/KJ4EBs+lVDR3veyJm+kXQ99b21/+jh5Xos1AnX5iItreGCc=
-----END CERTIFICATE-----
''';

/// Let's Encrypt R10 intermediate (RSA chain hedge).
/// Mar 2024 – Mar 2027. SPKI K7rZOrXHknnsEhUH8nLL4MZkejquUuIvOIr6tCa0rbo=
const String _r10Pem = '''
-----BEGIN CERTIFICATE-----
MIIFBTCCAu2gAwIBAgIQS6hSk/eaL6JzBkuoBI110DANBgkqhkiG9w0BAQsFADBP
MQswCQYDVQQGEwJVUzEpMCcGA1UEChMgSW50ZXJuZXQgU2VjdXJpdHkgUmVzZWFy
Y2ggR3JvdXAxFTATBgNVBAMTDElTUkcgUm9vdCBYMTAeFw0yNDAzMTMwMDAwMDBa
Fw0yNzAzMTIyMzU5NTlaMDMxCzAJBgNVBAYTAlVTMRYwFAYDVQQKEw1MZXQncyBF
bmNyeXB0MQwwCgYDVQQDEwNSMTAwggEiMA0GCSqGSIb3DQEBAQUAA4IBDwAwggEK
AoIBAQDPV+XmxFQS7bRH/sknWHZGUCiMHT6I3wWd1bUYKb3dtVq/+vbOo76vACFL
YlpaPAEvxVgD9on/jhFD68G14BQHlo9vH9fnuoE5CXVlt8KvGFs3Jijno/QHK20a
/6tYvJWuQP/py1fEtVt/eA0YYbwX51TGu0mRzW4Y0YCF7qZlNrx06rxQTOr8IfM4
FpOUurDTazgGzRYSespSdcitdrLCnF2YRVxvYXvGLe48E1KGAdlX5jgc3421H5KR
mudKHMxFqHJV8LDmowfs/acbZp4/SItxhHFYyTr6717yW0QrPHTnj7JHwQdqzZq3
DZb3EoEmUVQK7GH29/Xi8orIlQ2NAgMBAAGjgfgwgfUwDgYDVR0PAQH/BAQDAgGG
MB0GA1UdJQQWMBQGCCsGAQUFBwMCBggrBgEFBQcDATASBgNVHRMBAf8ECDAGAQH/
AgEAMB0GA1UdDgQWBBS7vMNHpeS8qcbDpHIMEI2iNeHI6DAfBgNVHSMEGDAWgBR5
tFnme7bl5AFzgAiIyBpY9umbbjAyBggrBgEFBQcBAQQmMCQwIgYIKwYBBQUHMAKG
Fmh0dHA6Ly94MS5pLmxlbmNyLm9yZy8wEwYDVR0gBAwwCjAIBgZngQwBAgEwJwYD
VR0fBCAwHjAcoBqgGIYWaHR0cDovL3gxLmMubGVuY3Iub3JnLzANBgkqhkiG9w0B
AQsFAAOCAgEAkrHnQTfreZ2B5s3iJeE6IOmQRJWjgVzPw139vaBw1bGWKCIL0vIo
zwzn1OZDjCQiHcFCktEJr59L9MhwTyAWsVrdAfYf+B9haxQnsHKNY67u4s5Lzzfd
u6PUzeetUK29v+PsPmI2cJkxp+iN3epi4hKu9ZzUPSwMqtCceb7qPVxEbpYxY1p9
1n5PJKBLBX9eb9LU6l8zSxPWV7bK3lG4XaMJgnT9x3ies7msFtpKK5bDtotij/l0
GaKeA97pb5uwD9KgWvaFXMIEt8jVTjLEvwRdvCn294GPDF08U8lAkIv7tghluaQh
1QnlE4SEN4LOECj8dsIGJXpGUk3aU3KkJz9icKy+aUgA+2cP21uh6NcDIS3XyfaZ
QjmDQ993ChII8SXWupQZVBiIpcWO4RqZk3lr7Bz5MUCwzDIA359e57SSq5CCkY0N
4B6Vulk7LktfwrdGNVI5BsC9qqxSwSKgRJeZ9wygIaehbHFHFhcBaMDKpiZlBHyz
rsnnlFXCb5s8HKn5LsUgGvB24L7sGNZP2CX7dhHov+YhD+jozLW2p9W4959Bz2Ei
RmqDtmiXLnzqTpXbI+suyCsohKRg6Un0RC47+cpiVwHiXZAW+cn8eiNIjqbVgXLx
KPpdzvvtTnOPlC7SQZSYmdunr3Bf9b77AiC/ZidstK36dRILKz7OA54=
-----END CERTIFICATE-----
''';

/// Let's Encrypt R11 intermediate (RSA chain hedge).
/// Mar 2024 – Mar 2027. SPKI bdrBhpj38ffhxpubzkINl0rG+UyossdhcBYj+Zx2fcc=
const String _r11Pem = '''
-----BEGIN CERTIFICATE-----
MIIFBjCCAu6gAwIBAgIRAIp9PhPWLzDvI4a9KQdrNPgwDQYJKoZIhvcNAQELBQAw
TzELMAkGA1UEBhMCVVMxKTAnBgNVBAoTIEludGVybmV0IFNlY3VyaXR5IFJlc2Vh
cmNoIEdyb3VwMRUwEwYDVQQDEwxJU1JHIFJvb3QgWDEwHhcNMjQwMzEzMDAwMDAw
WhcNMjcwMzEyMjM1OTU5WjAzMQswCQYDVQQGEwJVUzEWMBQGA1UEChMNTGV0J3Mg
RW5jcnlwdDEMMAoGA1UEAxMDUjExMIIBIjANBgkqhkiG9w0BAQEFAAOCAQ8AMIIB
CgKCAQEAuoe8XBsAOcvKCs3UZxD5ATylTqVhyybKUvsVAbe5KPUoHu0nsyQYOWcJ
DAjs4DqwO3cOvfPlOVRBDE6uQdaZdN5R2+97/1i9qLcT9t4x1fJyyXJqC4N0lZxG
AGQUmfOx2SLZzaiSqhwmej/+71gFewiVgdtxD4774zEJuwm+UE1fj5F2PVqdnoPy
6cRms+EGZkNIGIBloDcYmpuEMpexsr3E+BUAnSeI++JjF5ZsmydnS8TbKF5pwnnw
SVzgJFDhxLyhBax7QG0AtMJBP6dYuC/FXJuluwme8f7rsIU5/agK70XEeOtlKsLP
Xzze41xNG/cLJyuqC0J3U095ah2H2QIDAQABo4H4MIH1MA4GA1UdDwEB/wQEAwIB
hjAdBgNVHSUEFjAUBggrBgEFBQcDAgYIKwYBBQUHAwEwEgYDVR0TAQH/BAgwBgEB
/wIBADAdBgNVHQ4EFgQUxc9GpOr0w8B6bJXELbBeki8m47kwHwYDVR0jBBgwFoAU
ebRZ5nu25eQBc4AIiMgaWPbpm24wMgYIKwYBBQUHAQEEJjAkMCIGCCsGAQUFBzAC
hhZodHRwOi8veDEuaS5sZW5jci5vcmcvMBMGA1UdIAQMMAowCAYGZ4EMAQIBMCcG
A1UdHwQgMB4wHKAaoBiGFmh0dHA6Ly94MS5jLmxlbmNyLm9yZy8wDQYJKoZIhvcN
AQELBQADggIBAE7iiV0KAxyQOND1H/lxXPjDj7I3iHpvsCUf7b632IYGjukJhM1y
v4Hz/MrPU0jtvfZpQtSlET41yBOykh0FX+ou1Nj4ScOt9ZmWnO8m2OG0JAtIIE38
01S0qcYhyOE2G/93ZCkXufBL713qzXnQv5C/viOykNpKqUgxdKlEC+Hi9i2DcaR1
e9KUwQUZRhy5j/PEdEglKg3l9dtD4tuTm7kZtB8v32oOjzHTYw+7KdzdZiw/sBtn
UfhBPORNuay4pJxmY/WrhSMdzFO2q3Gu3MUBcdo27goYKjL9CTF8j/Zz55yctUoV
aneCWs/ajUX+HypkBTA+c8LGDLnWO2NKq0YD/pnARkAnYGPfUDoHR9gVSp/qRx+Z
WghiDLZsMwhN1zjtSC0uBWiugF3vTNzYIEFfaPG7Ws3jDrAMMYebQ95JQ+HIBD/R
PBuHRTBpqKlyDnkSHDHYPiNX3adPoPAcgdF3H2/W0rmoswMWgTlLn1Wu0mrks7/q
pdWfS6PJ1jty80r2VKsM/Dj3YIDfbjXKdaFU5C+8bhfJGqU3taKauuz0wHVGT3eo
6FlWkWYtbt4pgdamlwVeZEW+LM7qZEJEsMNPrfC03APKmZsJgpWCDWOKZvkZcvjV
uYkQ4omYCTX5ohy+knMjdOmdH9c7SpqEWBDC86fiNex+O0XOMEZSa8DA
-----END CERTIFICATE-----
''';

/// All pinned CA certificates concatenated (the trust store).
const String _pinnedCaPem =
    _ye1Pem +
    _ye2Pem +
    _rootYePem +
    _isrgRootX2Pem +
    _isrgRootX1Pem +
    _r10Pem +
    _r11Pem;

/// SPKI SHA-256 pins (base64), verified against the live chain on
/// 4 Dec 2026. Both current leaves are pinned, plus every CA in the
/// trust store. Leaf pins are for the badCertificateCallback layer
/// only; they expire with the leaf (~60-90 days) and are NOT what
/// keeps the app working — the CA pins in the trust store do that.
const Set<String> _pinnedSpkiHashes = <String>{
  // Current leaves (expire 3 Mar 2027).
  'BY1mOUuQIRRlEb3eRSaEzYeO8BvIWM+jLmjnl+Xslj8=', // api.traceverisys.com
  'wevhr9hOPjqKaZbMcs3BvKB/VyffHjzymI00mZ08ZUs=', // qalamix.app
  // CAs.
  'brzvtCELCIZUo4sD/qPX0ccRtPsd3DY6RfmxpOU9oB4=', // YE1
  's/tdAOmUzd8syaTuqfgGvFcn6DzA5Cmb+Vby1ST+U3Y=', // YE2
  'sCkq5UWXjg+7mKu9lMhhYF5bGLsy7VI/UNW3tccdR7w=', // Root YE
  'diGVwiVYbubAI3RW4hB9xU8e/CH2GnkuvVFZE8zmgzI=', // ISRG Root X2
  'C5+lpZ7tcVwmwQIMcRtPbsQtWLABXhQzejna0wHFr8M=', // ISRG Root X1
  'K7rZOrXHknnsEhUH8nLL4MZkejquUuIvOIr6tCa0rbo=', // R10
  'bdrBhpj38ffhxpubzkINl0rG+UyossdhcBYj+Zx2fcc=', // R11
};

/// The pinned SPKI hashes (exposed for tests).
@visibleForTesting
Set<String> get qalamixPinnedSpkiHashes => _pinnedSpkiHashes;

/// The pinned CA PEM bundle (exposed for tests).
@visibleForTesting
String get qalamixPinnedCaPem => _pinnedCaPem;

SecurityContext? _pinnedContext;

/// The trust store used by every API call: ONLY the pinned CAs.
/// Built once; `withTrustedRoots: false` means the device's system
/// CAs are NOT trusted here at all.
SecurityContext qalamixPinnedSecurityContext() {
  final cached = _pinnedContext;
  if (cached != null) return cached;
  final context = SecurityContext(withTrustedRoots: false);
  context.setTrustedCertificatesBytes(utf8.encode(_pinnedCaPem));
  _pinnedContext = context;
  return context;
}

/// Computes the base64 SHA-256 of the SubjectPublicKeyInfo of a
/// DER-encoded X.509 certificate, or null when the bytes do not
/// parse. Pure Dart (no extra dependency): a minimal DER walker
/// finds the SPKI — the SEQUENCE inside the TBS certificate whose
/// first child is a SEQUENCE (AlgorithmIdentifier) and whose second
/// child is a BIT STRING (the public key).
String? qalamixSpkiSha256(Uint8List certDer) {
  final spki = _spkiFromCertDer(certDer);
  if (spki == null) return null;
  return base64Encode(sha256.convert(spki).bytes);
}

/// True when [base64Hash] is one of the pinned SPKI hashes.
bool qalamixIsPinnedSpki(String base64Hash) =>
    _pinnedSpkiHashes.contains(base64Hash);

/// badCertificateCallback target: accepts a presented certificate
/// only when its SPKI hash is in the pinned set. Fail closed —
/// anything unparseable or unpinned is rejected.
///
/// NOTE: Dart only calls this callback when platform validation has
/// already failed, so this layer can never weaken the restricted
/// trust store (layer 1) — it only ever rescues a pinned cert that
/// failed validation for a transient reason, or rejects the rest.
bool qalamixValidateCertificate(X509Certificate cert) {
  final hash = qalamixSpkiSha256(cert.der);
  return hash != null && _pinnedSpkiHashes.contains(hash);
}

/// A new [HttpClient] pinned to the Qalamix CAs: restricted trust
/// store + SPKI callback. Used by the API transport for every
/// request / download / upload.
HttpClient qalamixNewPinnedHttpClient() {
  final client = HttpClient(context: qalamixPinnedSecurityContext());
  client.badCertificateCallback =
      (X509Certificate cert, String host, int port) =>
          qalamixValidateCertificate(cert);
  return client;
}

// --- Minimal DER helpers (SPKI extraction) -------------------------------

/// Reads one DER TLV at [offset]. Returns (tag, headerLength,
/// contentLength), or null when the bytes are truncated.
(int, int, int)? _readTlv(Uint8List bytes, int offset) {
  if (offset >= bytes.length) return null;
  final tag = bytes[offset];
  var pos = offset + 1;
  if (pos >= bytes.length) return null;
  var length = bytes[pos];
  pos++;
  if (length & 0x80 != 0) {
    final lengthBytes = length & 0x7F;
    if (lengthBytes == 0 ||
        lengthBytes > 4 ||
        pos + lengthBytes > bytes.length) {
      return null;
    }
    length = 0;
    for (var i = 0; i < lengthBytes; i++) {
      length = (length << 8) | bytes[pos++];
    }
  }
  if (pos + length > bytes.length) return null;
  return (tag, pos - offset, length);
}

/// The SPKI bytes of a DER certificate, or null when they cannot be
/// found. Certificate ::= SEQUENCE { tbsCertificate, ... };
/// inside the TBS certificate the SPKI is the SEQUENCE whose first
/// child is a SEQUENCE and whose second child is a BIT STRING.
Uint8List? _spkiFromCertDer(Uint8List der) {
  final outer = _readTlv(der, 0);
  if (outer == null || outer.$1 != 0x30) return null;
  final tbs = _readTlv(der, outer.$2);
  if (tbs == null || tbs.$1 != 0x30) return null;
  var pos = outer.$2 + tbs.$2;
  final tbsEnd = pos + tbs.$3;
  while (pos < tbsEnd) {
    final child = _readTlv(der, pos);
    if (child == null) return null;
    final (tag, headerLen, contentLen) = child;
    if (tag == 0x30) {
      final first = _readTlv(der, pos + headerLen);
      if (first != null && first.$1 == 0x30) {
        final second = _readTlv(
          der,
          pos + headerLen + first.$2 + first.$3,
        );
        if (second != null && second.$1 == 0x03) {
          return der.sublist(pos, pos + headerLen + contentLen);
        }
      }
    }
    pos += headerLen + contentLen;
  }
  return null;
}
