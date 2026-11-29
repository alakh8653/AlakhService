// A walk through the real app, on a real phone, against a running backend: sign in, search and filters, a
// service, booking, chat, repeat and cancel, the walk-in line, every Profile screen, dark mode, and (with an
// owner account) every screen of the business side. Each step logs "PHONE| STEP <name> OK" or "FAIL" with what
// was on screen, so a run can be read from `adb logcat -s flutter` without capturing the phone's screen.
//
//   flutter build apk --debug -t integration_test/phone_walkthrough_test.dart \
//     --dart-define=API_BASE_URL=http://localhost:3000 --dart-define=PHONE_EMAIL=... --dart-define=PHONE_PASSWORD=... //     [--dart-define=PHONE_OWNER_EMAIL=... --dart-define=PHONE_OWNER_PASSWORD=...]
//   adb install -r build/app/outputs/flutter-apk/app-debug.apk && adb reverse tcp:3000 tcp:3000
//   adb shell am start -n com.alakhservice.alakh_service/.MainActivity
//
// It needs a customer account, and an approved shop that is open now with a "Haircut" at ₹300 (PHONE_SERVICE
// and PHONE_PRICE choose another). The test installs as the app itself: reinstall the normal build afterwards.
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:alakh_service/core/di/injection_container.dart' as di;
import 'package:alakh_service/main.dart' as app;
import 'package:alakh_service/security/secure_storage.dart';
import 'package:alakh_service/shared/widgets/service_card.dart';

const _email = String.fromEnvironment('PHONE_EMAIL');
const _password = String.fromEnvironment('PHONE_PASSWORD');
const _service = String.fromEnvironment('PHONE_SERVICE', defaultValue: 'Haircut');
// Search results show no shop name, so the test's shop is told apart by its price.
const _price = String.fromEnvironment('PHONE_PRICE', defaultValue: '₹300');

final _results = <String>[];

void log(String line) {
  // ignore: avoid_print
  print('PHONE| $line');
}

List<String> screenTexts() {
  final out = <String>[];
  for (final e in find.byWidgetPredicate((w) => w is Text || w is RichText || w is EditableText).evaluate()) {
    final w = e.widget;
    final s = switch (w) {
      Text t => t.data ?? t.textSpan?.toPlainText(),
      RichText r => r.text.toPlainText(),
      EditableText t => '[field: ${t.controller.text}]',
      _ => null,
    };
    if (s != null && s.trim().isNotEmpty && !out.contains(s.trim())) out.add(s.trim().replaceAll('\n', ' '));
  }
  return out;
}

void dumpScreen(String why) {
  final texts = screenTexts();
  log('SCREEN ($why): ${texts.take(80).join(' • ')}');
}

/// Pumps frames until [finder] shows, for up to [seconds]. Real network calls run in between.
Future<bool> waitFor(WidgetTester tester, Finder finder, {int seconds = 20}) async {
  final end = DateTime.now().add(Duration(seconds: seconds));
  while (DateTime.now().isBefore(end)) {
    await tester.pump(const Duration(milliseconds: 250));
    try {
      if (finder.evaluate().isNotEmpty) return true;
    } on StateError {
      // A .first/.last finder with nothing to pick yet.
    }
  }
  return false;
}

Future<void> settle(WidgetTester tester, [int ms = 1500]) async {
  for (var i = 0; i < ms ~/ 250; i++) {
    await tester.pump(const Duration(milliseconds: 250));
  }
}

Future<void> must(WidgetTester tester, Finder finder, String what, {int seconds = 20}) async {
  if (!await waitFor(tester, finder, seconds: seconds)) throw StateError('not shown: $what');
}

Future<void> tapOn(WidgetTester tester, Finder finder, String what, {int seconds = 20}) async {
  await must(tester, finder, what, seconds: seconds);
  final target = finder.first;
  await tester.ensureVisible(target);
  await settle(tester, 500);
  await tester.tap(target, warnIfMissed: false);
  await settle(tester, 750);
}

Future<void> step(WidgetTester tester, String name, Future<void> Function() body) async {
  log('STEP $name …');
  try {
    await body();
    _results.add('OK   $name');
    log('STEP $name OK');
    dumpScreen('after $name');
  } catch (e) {
    _results.add('FAIL $name: $e');
    log('STEP $name FAIL: $e');
    dumpScreen('failed $name');
  }
  final ex = tester.takeException();
  if (ex != null) {
    _results.add('ERR  $name: ${ex.toString().split('\n').first}');
    log('STEP $name FRAMEWORK ERROR: $ex');
  }
}

/// Back to the first screen of the signed-in app, then onto a bottom tab.
Future<void> goTab(WidgetTester tester, String label) async {
  final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
  nav.popUntil((r) => r.isFirst);
  await settle(tester, 750);
  await tapOn(tester, find.text(label).last, 'tab $label');
}

final _time = RegExp(r'^\d{1,2}:\d{2} (AM|PM)$');

// Rows the screen sweep never opens: they sign out, delete, cancel, call or start something new.
final _risky = RegExp(r'log ?out|delete|remove|cancel|decline|call|switch|offer your services|sign out', caseSensitive: false);
final _errorText = RegExp(r"something went wrong|couldn't|could not|failed|not found|error", caseSensitive: false);

/// The titles of the list rows on screen, in order.
List<String> tileTitles() {
  final out = <String>[];
  for (final e in find.byType(ListTile).evaluate()) {
    final title = (e.widget as ListTile).title;
    String? s;
    if (title is Text) s = title.data ?? title.textSpan?.toPlainText();
    if (s != null && s.trim().isNotEmpty && !out.contains(s)) out.add(s);
  }
  return out;
}

/// Opens every list row on the current screen in turn, records what each shows, and comes back.
Future<void> sweep(WidgetTester tester, String where, {Future<void> Function()? back}) async {
  // Rows further down a lazy list only exist once scrolled to, so collect them on the way down.
  final titles = tileTitles();
  final list = find.byType(Scrollable).first;
  for (var i = 0; i < 10 && list.evaluate().isNotEmpty; i++) {
    await tester.drag(list, const Offset(0, -400), warnIfMissed: false);
    await settle(tester, 500);
    for (final t in tileTitles()) {
      if (!titles.contains(t)) titles.add(t);
    }
  }
  log('SWEEP $where: ${titles.join(' | ')}');
  for (final title in titles) {
    if (_risky.hasMatch(title)) {
      log('SWEEP skip "$title"');
      continue;
    }
    await step(tester, '$where › $title', () async {
      final row = find.widgetWithText(ListTile, title);
      if (row.evaluate().isEmpty) {
        await tester.scrollUntilVisible(row, 300, scrollable: find.byType(Scrollable).first, maxScrolls: 30);
      }
      await tapOn(tester, row, title, seconds: 10);
      await settle(tester, 3000);
      final bad = screenTexts().where(_errorText.hasMatch).toList();
      if (bad.isNotEmpty) log('WARN "$title" shows: ${bad.join(' • ')}');
    });
    if (back != null) {
      await back();
    } else {
      await tester.state<NavigatorState>(find.byType(Navigator).first).maybePop();
      await settle(tester, 1200);
    }
  }
}

Future<void> signIn(WidgetTester tester, String email, String password) async {
  await must(tester, find.text('Login'), 'login button', seconds: 40);
  final fields = find.byType(TextFormField);
  await tester.enterText(fields.at(0), email);
  await tester.enterText(fields.at(1), password);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await settle(tester, 1500);
  if (find.text('Login').evaluate().isNotEmpty) await tapOn(tester, find.text('Login'), 'login button');
}

/// Searches for the test service and opens the test shop's card.
Future<void> openTestService(WidgetTester tester) async {
  await goTab(tester, 'Services');
  await settle(tester, 1500);
  await tester.enterText(find.byType(TextField).first, _service);
  await tester.testTextInput.receiveAction(TextInputAction.search);
  final card = find.ancestor(of: find.text(_price), matching: find.byType(ServiceCard));
  await tapOn(tester, card, '$_service at $_price', seconds: 30);
  await must(tester, find.text('Book Now'), 'Book Now');
}

Future<void> signOut(WidgetTester tester, String profileTab) async {
  await goTab(tester, profileTab);
  final out = find.textContaining(RegExp('Log ?out|Sign ?out', caseSensitive: false));
  await tapOn(tester, out, 'sign out');
  await settle(tester, 1000);
  final confirm = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextButton));
  if (confirm.evaluate().isNotEmpty) await tester.tap(confirm.last);
  await must(tester, find.text('Login'), 'back at sign-in', seconds: 30);
}

const _ownerEmail = String.fromEnvironment('PHONE_OWNER_EMAIL');
const _ownerPassword = String.fromEnvironment('PHONE_OWNER_PASSWORD');

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('phone walkthrough', (tester) async {
    log('START api=${const String.fromEnvironment('API_BASE_URL')} user=${_email.isEmpty ? 'missing' : 'set'}');
    // A clean start: no session or settings left from earlier use of the app.
    await SecureStorageService().deleteAll();
    (await SharedPreferences.getInstance()).clear();
    await di.sl.reset();
    app.main();

    await step(tester, 'sign-in screen', () async {
      await must(tester, find.text('Login'), 'login button', seconds: 40);
      // The screens before signing in: registration and forgotten password.
      await tapOn(tester, find.text('Register'), 'Register');
      await settle(tester, 2000);
      dumpScreen('register');
      await tester.state<NavigatorState>(find.byType(Navigator).first).maybePop();
      await settle(tester, 1000);
      await tapOn(tester, find.text('Forgot Password?'), 'Forgot Password?');
      await settle(tester, 2000);
      dumpScreen('forgot password');
      await tester.state<NavigatorState>(find.byType(Navigator).first).maybePop();
      await settle(tester, 1000);
    });

    await step(tester, 'sign in', () async {
      await signIn(tester, _email, _password);
      await must(tester, find.text('Bookings'), 'signed-in tabs', seconds: 40);
    });

    await step(tester, 'home search', () async {
      await settle(tester, 2000);
      await tester.enterText(find.byType(TextField).first, _service);
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await must(tester, find.text(_price), "the test shop's $_service", seconds: 30);
    });

    await step(tester, 'search sort and filters', () async {
      await tapOn(tester, find.text('Sort'), 'Sort');
      await settle(tester, 1500);
      dumpScreen('sort open');
      await tester.state<NavigatorState>(find.byType(Navigator).first).maybePop();
      await settle(tester, 1000);
      await tapOn(tester, find.text('4★ & up'), '4★ & up');
      await settle(tester, 2500);
      dumpScreen('4 stars and up');
      await tapOn(tester, find.text('4★ & up'), '4★ & up off');
      await settle(tester, 2000);
      await tapOn(tester, find.text('Home visit'), 'Home visit');
      await settle(tester, 2500);
      dumpScreen('home visit only');
      await tapOn(tester, find.text('Home visit'), 'Home visit off');
      await settle(tester, 2000);
    });

    await step(tester, 'open service', () => openTestService(tester));

    await step(tester, 'walk-in line offered', () async {
      await must(
          tester, find.textContaining(RegExp("Join today's line now|join the queue|in line|wait")), 'walk-in choice',
          seconds: 15);
    });

    var booked = false;
    await step(tester, 'book for tomorrow', () async {
      await tapOn(tester, find.text('Book Now'), 'Book Now');
      await must(tester, find.text('Confirm Booking'), 'booking page');
      await tapOn(tester, find.text('Tomorrow'), 'Tomorrow');
      await settle(tester, 2500);
      final times = find.byWidgetPredicate((w) => w is Text && _time.hasMatch(w.data ?? ''));
      await tapOn(tester, times, 'a free time');
      dumpScreen('before confirm');
      await tapOn(tester, find.text('Confirm Booking'), 'Confirm Booking');
      await must(tester, find.textContaining(RegExp('Booking requested|Booking confirmed')), 'booking result',
          seconds: 40);
      booked = true;
      dumpScreen('booked');
      await tapOn(tester, find.text('View my bookings'), 'View my bookings');
    });

    await step(tester, 'bookings list', () async {
      await goTab(tester, 'Bookings');
      await must(tester, find.textContaining(_service), 'the booking in the list', seconds: 30);
    });

    await step(tester, 'booking details', () async {
      await tapOn(tester, find.textContaining(_service), 'booking card');
      await must(tester, find.textContaining(RegExp('Booking details|Booking #|Cancel booking')), 'details', seconds: 30);
    });

    await step(tester, 'chat', () async {
      await tapOn(tester, find.textContaining(RegExp(r'^Chat')), 'Chat');
      await must(tester, find.textContaining(RegExp('No messages yet|Write a message')), 'chat page', seconds: 30);
      await tester.enterText(find.byType(TextField).last, 'Hello from the phone test');
      await settle(tester, 300);
      final send = find.byWidgetPredicate(
          (w) => (w is IconButton && (w.tooltip == 'Send')) || (w is Icon && w.icon == Icons.send));
      await tapOn(tester, send, 'Send');
      await must(tester, find.text('Hello from the phone test'), 'sent message', seconds: 20);
      await settle(tester, 3000);
      dumpScreen('chat after send');
      await tester.pageBack();
      await settle(tester, 1000);
    });

    await step(tester, 'repeat booking', () async {
      final repeat = find.textContaining(RegExp('Repeat', caseSensitive: false));
      await tapOn(tester, repeat, 'Repeat this booking');
      await settle(tester, 1500);
      dumpScreen('repeat sheet');
      final go = find.textContaining(RegExp(r'^(Book|Repeat|Confirm)'));
      await tapOn(tester, go.last, 'confirm repeat');
      await must(tester, find.textContaining(RegExp('Booked|booked|visits')), 'repeat result', seconds: 40);
      await settle(tester, 1500);
      final close = find.textContaining(RegExp(r'^(OK|Done|Close)$'));
      if (close.evaluate().isNotEmpty) await tapOn(tester, close, 'close');
    });

    await step(tester, 'cancel booking', () async {
      if (!booked) throw StateError('no booking to cancel');
      await goTab(tester, 'Bookings');
      await tapOn(tester, find.textContaining(_service), 'booking card', seconds: 30);
      await tapOn(tester, find.text('Cancel booking'), 'Cancel booking');
      await must(tester, find.text('Cancel this booking?'), 'confirm dialog');
      final yes = find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextButton));
      await tester.tap(yes.last);
      await must(tester, find.textContaining(RegExp('Booking cancelled|Cancelled')), 'cancelled', seconds: 30);
    });

    await step(tester, 'join walk-in line', () async {
      await openTestService(tester);
      await tapOn(tester, find.textContaining(RegExp("Join today's line now|join the queue")), 'join the line');
      await settle(tester, 1500);
      dumpScreen('after join tap');
      final confirm = find.textContaining(RegExp(r'^(Join|Confirm|Yes)'));
      if (find.text("You're in line").evaluate().isEmpty && confirm.evaluate().isNotEmpty) {
        await tapOn(tester, confirm.last, 'confirm join');
      }
      await must(tester, find.textContaining(RegExp("You're in line|in line")), 'in the line', seconds: 30);
    });

    await step(tester, 'notification settings', () async {
      await goTab(tester, 'Profile');
      await tapOn(tester, find.text('Notification settings'), 'Notification settings', seconds: 30);
      await must(tester, find.byType(Switch), 'switches', seconds: 20);
      await tester.tap(find.byType(Switch).first);
      await settle(tester, 2500);
      dumpScreen('settings after toggle');
    });

    await step(tester, 'app lock option', () async {
      await goTab(tester, 'Profile');
      await must(tester, find.text('App lock'), 'App lock setting', seconds: 20);
    });

    // Every other screen reachable from Profile.
    await goTab(tester, 'Profile');
    await settle(tester, 1500);
    await sweep(tester, 'Profile', back: () async {
      await goTab(tester, 'Profile');
      await settle(tester, 1000);
    });

    // Each main tab once more, in dark mode.
    await step(tester, 'dark mode', () async {
      await goTab(tester, 'Profile');
      await tapOn(tester, find.widgetWithText(ListTile, 'Theme'), 'Theme');
      await tapOn(tester, find.text('Dark').last, 'Dark');
      await settle(tester, 1000);
      for (final tab in ['Home', 'Services', 'Bookings', 'Profile']) {
        await goTab(tester, tab);
        await settle(tester, 2500);
        dumpScreen('dark $tab');
        final ex = tester.takeException();
        if (ex != null) throw StateError('dark $tab: $ex');
      }
      await tapOn(tester, find.widgetWithText(ListTile, 'Theme'), 'Theme');
      await tapOn(tester, find.text('System').last, 'System');
    });

    await step(tester, 'sign out', () => signOut(tester, 'Profile'));

    // The business side, as the shop's owner.
    if (_ownerEmail.isNotEmpty) {
      await step(tester, 'owner sign in', () async {
        await signIn(tester, _ownerEmail, _ownerPassword);
        await settle(tester, 3000);
        // An owner who last used the booking side opens there; switch to the business.
        if (find.text('Manage').evaluate().isEmpty) {
          await goTab(tester, 'Profile');
          await tapOn(tester, find.textContaining('Switch to my business'), 'Switch to my business', seconds: 30);
        }
        await must(tester, find.text('Manage'), 'business side', seconds: 40);
        await settle(tester, 2000);
      });
      await sweep(tester, 'Owner', back: () async {
        tester.state<NavigatorState>(find.byType(Navigator).first).popUntil((r) => r.isFirst);
        await settle(tester, 2000);
      });
      await step(tester, 'owner sign out', () => signOut(tester, 'Profile'));
    }

    log('SUMMARY ${_results.where((r) => r.startsWith('OK')).length}/${_results.where((r) => !r.startsWith('ERR')).length} steps passed');
    for (final r in _results) {
      log('RESULT $r');
    }
    log('DONE');
  }, timeout: const Timeout(Duration(minutes: 40)));
}
