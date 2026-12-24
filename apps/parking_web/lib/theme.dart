import 'package:flutter/material.dart';

/// Green is reserved for free spaces, so it always means the same thing.
abstract final class ParkingColors {
  static const background = Colors.white;
  static const surface = Color(0xFFF3F5F3);
  static const border = Color(0xFFDFE3DF);
  static const ink = Color(0xFF171B19);
  static const muted = Color(0xFF59615D);
  static const free = Color(0xFF0B7A4B);

  // The parking map is drawn as asphalt with painted lines.
  static const asphalt = Color(0xFF2B302E);
  static const asphaltLight = Color(0xFF3A403D);
  static const paint = Color(0xFFBCC4BF);
  static const car = Color(0xFF737D77);
  static const carGlass = Color(0xFF515955);
  static const freeOnAsphalt = Color(0xFF3DDC91);
  static const unsureOnAsphalt = Color(0xFFF0C35A);
}

final _shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(12));
const _buttonText = TextStyle(
  fontFamily: 'Manrope',
  fontWeight: FontWeight.w700,
  fontSize: 15,
);

final parkingTheme = ThemeData(
  useMaterial3: true,
  fontFamily: 'Manrope',
  scaffoldBackgroundColor: ParkingColors.background,
  colorScheme: ColorScheme.fromSeed(
    seedColor: ParkingColors.free,
    primary: ParkingColors.ink,
    onPrimary: Colors.white,
    surface: Colors.white,
    onSurface: ParkingColors.ink,
    outline: ParkingColors.muted,
  ),
  textTheme: const TextTheme(
    bodyMedium: TextStyle(fontSize: 15, height: 1.55, color: ParkingColors.ink),
    bodySmall: TextStyle(fontSize: 13, height: 1.5, color: ParkingColors.muted),
  ),
  filledButtonTheme: FilledButtonThemeData(
    style: FilledButton.styleFrom(
      minimumSize: const Size(48, 50),
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
      shape: _shape,
      textStyle: _buttonText,
    ),
  ),
  outlinedButtonTheme: OutlinedButtonThemeData(
    style: OutlinedButton.styleFrom(
      minimumSize: const Size(48, 50),
      side: const BorderSide(color: ParkingColors.border),
      shape: _shape,
      textStyle: _buttonText,
    ),
  ),
  textButtonTheme: TextButtonThemeData(
    style: TextButton.styleFrom(
      minimumSize: const Size(48, 48),
      shape: _shape,
      textStyle: _buttonText,
    ),
  ),
  dialogTheme: const DialogThemeData(
    backgroundColor: Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.all(Radius.circular(20)),
    ),
  ),
);
