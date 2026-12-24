import 'package:flutter/material.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'adminbeta_page.dart';
import 'data/parking_api.dart';
import 'home_page.dart';
import 'replay_page.dart';
import 'theme.dart';

void main() {
  usePathUrlStrategy();
  runApp(const ParkingApp());
}

class ParkingApp extends StatelessWidget {
  const ParkingApp({super.key, this.api});
  final ParkingApi? api;

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Spotlens: find a free parking space',
    debugShowCheckedModeBanner: false,
    theme: parkingTheme,
    routes: {
      // Not linked from the visitor page. Both open by typing the address.
      '/replay': (_) => const ReplayPage(),
      '/adminbeta': (_) => const AdminBetaPage(),
    },
    home: HomePage(api: api),
  );
}
