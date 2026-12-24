import 'package:flutter/material.dart';
import 'data/parking_snapshot.dart';
import 'home_page.dart';
import 'theme.dart';
import 'backend_home.dart';
import 'data/parking_api.dart';
import 'replay_page.dart';
import 'adminbeta_page.dart';
import 'package:flutter_web_plugins/url_strategy.dart';

void main() {
  usePathUrlStrategy();
  runApp(const ParkingApp());
}

class ParkingApp extends StatelessWidget {
  const ParkingApp({super.key, this.snapshot, this.api});

  final ParkingSnapshot? snapshot;
  final ParkingApi? api;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Parking — Find your next space',
      debugShowCheckedModeBanner: false,
      theme: parkingTheme,
      routes: {
        '/replay': (_) => const ReplayPage(),
        '/adminbeta': (_) => const AdminBetaPage(),
      },
      home: snapshot == null
          ? BackendHome(api: api)
          : ParkingHomePage(snapshot: snapshot!),
    );
  }
}
