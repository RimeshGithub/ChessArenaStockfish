import 'package:chess_arena/ai/uci/android_stockfish_transport.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('nativeLibraryDirFromMaps', () {
    const extracted = '''
7a00000000-7a00001000 r--p 00000000 fd:00 1  /system/lib64/libc.so
7a10000000-7a10200000 r-xp 00000000 fd:00 22  /data/app/~~abc==/com.chessarena.chess_arena-xyz==/lib/arm64/libflutter.so
7a20000000-7a20001000 rw-p 00000000 00:00 0
''';

    test('finds the folder libflutter.so was loaded from', () {
      expect(
        nativeLibraryDirFromMaps(extracted),
        equals('/data/app/~~abc==/com.chessarena.chess_arena-xyz==/lib/arm64'),
      );
    });

    test('also works from libapp.so', () {
      expect(
        nativeLibraryDirFromMaps(
            '7a1-7a2 r-xp 0 fd:00 3  /data/app/x/lib/arm64/libapp.so\n'),
        equals('/data/app/x/lib/arm64'),
      );
    });

    test('returns null when the libraries are still inside the APK', () {
      expect(
        nativeLibraryDirFromMaps(
            '7a1-7a2 r-xp 0 fd:00 3  /data/app/x/base.apk!/lib/arm64-v8a/libflutter.so\n'),
        isNull,
      );
    });

    test('returns null when neither library is mapped', () {
      expect(nativeLibraryDirFromMaps('7a1-7a2 r--p 0 fd:00 1  /system/lib64/libc.so\n'),
          isNull);
      expect(nativeLibraryDirFromMaps(''), isNull);
    });
  });
}
