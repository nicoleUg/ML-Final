import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'device.dart';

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

  static Future<Clima> consultar(double latitud, double longitud) async {
    final url = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': latitud.toString(),
      'longitude': longitud.toString(),
      'current':
          'temperature_2m,relative_humidity_2m,wind_speed_10m,precipitation',
      'timezone': 'America/La_Paz',
    });
    const espera = Duration(seconds: 12);
    final cliente = HttpClient()..connectionTimeout = espera;
    try {
      final solicitud = await cliente.getUrl(url).timeout(espera);
      final respuesta = await solicitud.close().timeout(espera);
      if (respuesta.statusCode != HttpStatus.ok) {
        throw const HttpException(
          'El servicio meteorológico no respondió correctamente.',
        );
      }
      final texto = await respuesta
          .transform(utf8.decoder)
          .join()
          .timeout(espera);
      final datos = jsonDecode(texto) as Map<String, dynamic>;
      final actual = datos['current'] as Map<String, dynamic>;
      return Clima(
        (actual['time'] as String).replaceFirst('T', ' · '),
        actual['temperature_2m'] as num,
        actual['relative_humidity_2m'] as num,
        actual['wind_speed_10m'] as num,
        actual['precipitation'] as num,
      );
    } finally {
      cliente.close(force: true);
    }
  }
}

typedef ConsultarClima =
    Future<Clima> Function(double latitud, double longitud);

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
