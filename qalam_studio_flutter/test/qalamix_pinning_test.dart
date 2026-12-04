// Certificate pinning tests (M-03, Dec 2026).
//
// Verifies, without any network:
//  * the pinned CA PEM bundle parses into a SecurityContext
//    (a corrupted PEM would throw here, not on a user's phone);
//  * the pure-Dart SPKI extractor reproduces the known SPKI
//    SHA-256 hashes of all seven pinned CA certificates
//    (computed with openssl from the live chain on 4 Dec 2026);
//  * the pinned hash set contains the two current leaf pins and
//    rejects anything else;
//  * the badCertificateCallback logic accepts a pinned certificate
//    and rejects an unparseable one (fail closed).
//
// The live end-to-end check (a pinned-only TLS handshake to both
// hosts, no system roots) was done with openssl/Python on 4 Dec 2026
// and is recorded in the pinning file's doc comment — it cannot run
// in a unit test.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:qalam_studio/online/qalamix_pinning.dart';

/// Minimal X509Certificate stand-in carrying real DER bytes.
class _FakeCert implements X509Certificate {
  _FakeCert(this.der);

  @override
  final Uint8List der;

  @override
  String get subject => 'CN=fake';

  @override
  String get issuer => 'CN=fake';

  @override
  DateTime get startValidity => DateTime.utc(2026, 1, 1);

  @override
  DateTime get endValidity => DateTime.utc(2030, 1, 1);

  @override
  String get pem => '';

  @override
  Uint8List get sha1 => Uint8List(0);
}

/// Splits a PEM bundle into its DER blocks.
List<Uint8List> _pemBundleToDer(String bundle) {
  final blocks = RegExp(
    r'-----BEGIN CERTIFICATE-----([A-Za-z0-9+/=\s]+)-----END CERTIFICATE-----',
  ).allMatches(bundle);
  return blocks
      .map((m) => base64Decode(m.group(1)!.replaceAll(RegExp(r'\s'), '')))
      .toList();
}

void main() {
  group('qalamix pinning (M-03)', () {
    test('pinned CA bundle holds 7 certificates', () {
      expect(_pemBundleToDer(qalamixPinnedCaPem), hasLength(7));
    });

    test('pinned security context builds from the PEM bundle', () {
      // Throws on a malformed PEM — that must fail here in tests,
      // never at runtime on a user's phone.
      final context = qalamixPinnedSecurityContext();
      expect(context, isNotNull);
      // Cached: the same instance is reused, not rebuilt per call.
      expect(identical(context, qalamixPinnedSecurityContext()), isTrue);
    });

    test('SPKI extractor reproduces every pinned CA hash', () {
      const expected = <String>{
        'brzvtCELCIZUo4sD/qPX0ccRtPsd3DY6RfmxpOU9oB4=', // YE1
        's/tdAOmUzd8syaTuqfgGvFcn6DzA5Cmb+Vby1ST+U3Y=', // YE2
        'sCkq5UWXjg+7mKu9lMhhYF5bGLsy7VI/UNW3tccdR7w=', // Root YE
        'diGVwiVYbubAI3RW4hB9xU8e/CH2GnkuvVFZE8zmgzI=', // ISRG Root X2
        'C5+lpZ7tcVwmwQIMcRtPbsQtWLABXhQzejna0wHFr8M=', // ISRG Root X1
        'K7rZOrXHknnsEhUH8nLL4MZkejquUuIvOIr6tCa0rbo=', // R10
        'bdrBhpj38ffhxpubzkINl0rG+UyossdhcBYj+Zx2fcc=', // R11
      };
      final computed = _pemBundleToDer(qalamixPinnedCaPem)
          .map(qalamixSpkiSha256)
          .toSet();
      expect(computed, expected);
      for (final hash in computed) {
        expect(qalamixIsPinnedSpki(hash!), isTrue);
      }
    });

    test('pinned set holds both current leaf pins', () {
      expect(
        qalamixIsPinnedSpki(
          'BY1mOUuQIRRlEb3eRSaEzYeO8BvIWM+jLmjnl+Xslj8=',
        ),
        isTrue,
      ); // api.traceverisys.com leaf (expires 3 Mar 2027)
      expect(
        qalamixIsPinnedSpki(
          'wevhr9hOPjqKaZbMcs3BvKB/VyffHjzymI00mZ08ZUs=',
        ),
        isTrue,
      ); // qalamix.app leaf (expires 3 Mar 2027)
    });

    test('unpinned and tampered hashes are rejected', () {
      expect(
        qalamixIsPinnedSpki(
          'AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA=',
        ),
        isFalse,
      );
      // One character changed in a real pin.
      expect(
        qalamixIsPinnedSpki(
          'brzvtCELCIZUo4sD/qPX0ccRtPsd3DY6RfmxpOU9oB5=',
        ),
        isFalse,
      );
      expect(qalamixIsPinnedSpki(''), isFalse);
    });

    test('SPKI extraction returns null for garbage bytes', () {
      expect(qalamixSpkiSha256(Uint8List.fromList(<int>[1, 2, 3])), isNull);
      expect(qalamixSpkiSha256(Uint8List(0)), isNull);
    });

    test('certificate callback accepts a pinned cert, rejects garbage',
        () {
      // A real pinned CA certificate (YE1) presented to the callback.
      final ye1Der = _pemBundleToDer(qalamixPinnedCaPem).first;
      expect(qalamixValidateCertificate(_FakeCert(ye1Der)), isTrue);
      // Unparseable bytes: fail closed.
      expect(
        qalamixValidateCertificate(
          _FakeCert(Uint8List.fromList(<int>[0x30, 0x03, 0x02, 0x01, 0x05])),
        ),
        isFalse,
      );
    });

    test('pinned client factory returns a usable client', () {
      // HttpClient exposes badCertificateCallback as a setter only,
      // so the wiring is asserted by construction here and by the
      // qalamixValidateCertificate tests above.
      final client = qalamixNewPinnedHttpClient();
      expect(client, isNotNull);
      client.close();
    });
  });
}
