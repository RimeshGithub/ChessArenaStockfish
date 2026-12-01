import 'package:chess_arena/chess/models.dart';
import 'package:chess_arena/widgets/board_flipper.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Shows "<orientation>-<busy>" so tests can read what the builder received.
Widget probe(BuildContext c, PieceColor shown, bool busy) =>
    Text('${shown.name}-$busy', textDirection: TextDirection.ltr);

void main() {
  testWidgets('swaps orientation after the delay, halfway through the turn',
      (tester) async {
    var target = PieceColor.white;
    late StateSetter set;
    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(builder: (context, s) {
        set = s;
        return BoardFlipper(target: target, builder: probe);
      }),
    ));
    expect(find.text('white-false'), findsOneWidget);

    set(() => target = PieceColor.black);
    await tester.pump();
    // Waiting out the delay: still facing White, and the board is locked.
    expect(find.text('white-true'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 400)); // delay over
    expect(find.text('white-true'), findsOneWidget); // not swapped yet

    await tester.pump(const Duration(milliseconds: 300)); // past the midpoint
    expect(find.text('black-true'), findsOneWidget); // swapped, still turning

    await tester.pumpAndSettle();
    expect(find.text('black-false'), findsOneWidget); // done, unlocked
  });

  testWidgets('does nothing if the target flips back during the delay',
      (tester) async {
    var target = PieceColor.white;
    late StateSetter set;
    await tester.pumpWidget(MaterialApp(
      home: StatefulBuilder(builder: (context, s) {
        set = s;
        return BoardFlipper(target: target, builder: probe);
      }),
    ));

    set(() => target = PieceColor.black);
    await tester.pump(const Duration(milliseconds: 100));
    set(() => target = PieceColor.white); // e.g. the move was undone
    await tester.pumpAndSettle();
    expect(find.text('white-false'), findsOneWidget);
  });

  testWidgets('swaps instantly when the system asks to reduce motion',
      (tester) async {
    var target = PieceColor.white;
    late StateSetter set;
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(disableAnimations: true),
        child: child!,
      ),
      home: StatefulBuilder(builder: (context, s) {
        set = s;
        return BoardFlipper(target: target, builder: probe);
      }),
    ));

    set(() => target = PieceColor.black);
    await tester.pump();
    expect(find.text('black-false'), findsOneWidget);
  });
}
