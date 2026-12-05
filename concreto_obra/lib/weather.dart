import 'package:flutter/services.dart';

import 'device.dart';
import 'service.dart';

enum Ciudad {
  oruro('Oruro', -17.9715, -67.0932),
  laPaz('La Paz', -16.5000, -68.1500),
  santaCruz('Santa Cruz de la Sierra', -17.7863, -63.1812),
  cochabamba('Cochabamba', -17.3820, -66.1600),
  sucre('Sucre', -19.0333, -65.2627),
  potosi('Potosí', -19.5836, -65.7531),
  tarija('Tarija', -21.5355, -64.7296),
  trinidad('Trinidad (Beni)', -14.8322, -64.9033),
  cobija('Cobija (Pando)', -11.0267, -68.7692);

  const Ciudad(this.nombre, this.latitud, this.longitud);
  final String nombre;
  final double latitud, longitud;
}

class Clima {
  const Clima(
    this.hora,
    this.temperatura,
    this.humedad,
    this.viento,
    this.lluvia,
  );
  final String hora;
  final num temperatura, humedad, viento, lluvia;

  static Future<Clima> consultar(
    double latitud,
    double longitud, [
    DateTime? hora,
  ]) async {
    final data = await requestService(
      renderEndpoint,
      '/weather',
      body: {
        'mode': hora == null ? 'current' : 'hourly',
        'latitude': latitud,
        'longitude': longitud,
        if (hora != null) 'at': hora.toUtc().toIso8601String(),
      },
    );
    final local = data['time_bolivia'] as String;
    return Clima(
      local.substring(0, 16).replaceFirst('T', ' · '),
      data['temperature_c'] as num,
      data['humidity_pct'] as num,
      data['wind_kmh'] as num,
      data['precipitation_mmh'] as num,
    );
  }
}

typedef ConsultarClima =
    Future<Clima> Function(double latitud, double longitud, [DateTime? hora]);

String weatherMessage(Object? error) => error is ServiceException
    ? error.message
    : 'No se pudo consultar el clima. Reintenta.';

class LugarObra {
  const LugarObra(this.nombre, this.latitud, this.longitud);
  final String nombre;
  final double latitud, longitud;
}

Future<LugarObra> ubicacionDelDispositivo() async {
  final punto = await device.invokeMapMethod<String, double>('location');
  final latitud = punto?['latitude'];
  final longitud = punto?['longitude'];
  if (latitud == null ||
      longitud == null ||
      !latitud.isFinite ||
      !longitud.isFinite ||
      latitud.abs() > 90 ||
      longitud.abs() > 180) {
    throw const FormatException('Coordenadas GPS inválidas.');
  }
  return LugarObra('Mi ubicación', latitud, longitud);
}

String avisoUbicacion(Object error) => switch (error) {
  PlatformException(code: 'denied') =>
    'Permiso denegado. Puedes elegir una ciudad o cambiar el permiso en Ajustes.',
  PlatformException(code: 'disabled') =>
    'La ubicación está desactivada. Actívala en Ajustes o elige una ciudad.',
  PlatformException(code: 'timeout') =>
    'Se agotó la espera del GPS. Intenta de nuevo o elige una ciudad.',
  _ => 'No se pudo obtener la ubicación. Puedes elegir una ciudad.',
};
