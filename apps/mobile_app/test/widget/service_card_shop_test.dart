import 'package:alakh_service/features/services/data/models/service_model.dart';
import 'package:alakh_service/l10n/l10n.dart';
import 'package:alakh_service/shared/widgets/service_card.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Widget l10nApp(Widget child) => MaterialApp(
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(body: child),
    );

Map<String, dynamic> listing(String id, {String? shop}) => {
      'id': id,
      'shop_id': 'shop-$id',
      'name': 'Haircut',
      'price_cents': 30000,
      'duration_minutes': 30,
      'is_active': true,
      if (shop != null) 'shop_name': shop,
    };

void main() {
  test('a listing reads the name of the shop doing the work; a blank one counts as none', () {
    expect(ServiceModel.fromJson(listing('a', shop: ' Glow Salon ')).shopName, 'Glow Salon');
    expect(ServiceModel.fromJson(listing('b', shop: '')).shopName, isNull);
    expect(ServiceModel.fromJson(listing('c')).shopName, isNull);
    // Kept when the shop's rating is filled in later.
    expect(ServiceModel.fromJson(listing('d', shop: 'Glow Salon')).withRating(4.5, 10).shopName, 'Glow Salon');
  });

  testWidgets('two shops offering the same service can be told apart on their cards', (tester) async {
    await tester.pumpWidget(l10nApp(ListView(children: [
      ServiceCard(service: ServiceModel.fromJson(listing('a', shop: 'Glow Salon'))),
      ServiceCard(service: ServiceModel.fromJson(listing('b', shop: 'Style Studio'))),
      ServiceCard(service: ServiceModel.fromJson(listing('c'))),
    ])));
    await tester.pumpAndSettle();
    expect(find.text('Haircut'), findsNWidgets(3));
    expect(find.text('Glow Salon'), findsOneWidget);
    expect(find.text('Style Studio'), findsOneWidget);
  });
}
