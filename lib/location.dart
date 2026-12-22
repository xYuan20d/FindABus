import 'package:chelaile/chelaile.dart';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

/// An AMap adapter can return GeoPoint(..., system: CoordinateSystem.gcj).
/// Do not convert coordinates a second time in the bus API.
abstract interface class LocationProvider {
  Future<GeoPoint> locate({required bool requestPermission});
}

class LocationIssue implements Exception {
  final String message;
  final bool settings;
  const LocationIssue(this.message, {this.settings = false});
}

class RideFix {
  final GeoPoint point;
  final DateTime time;
  final double accuracy;
  const RideFix(this.point, this.time, this.accuracy);
}

abstract interface class RideLocationProvider {
  Future<Stream<RideFix>> watchRide({required bool requestPermission});
}

class DeviceLocation implements LocationProvider, RideLocationProvider {
  const DeviceLocation();
  Future<void> _check(bool requestPermission) async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const LocationIssue('请开启系统定位服务', settings: true);
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied && requestPermission) {
      permission = await Geolocator.requestPermission();
    }
    if (permission != LocationPermission.always &&
        permission != LocationPermission.whileInUse) {
      throw LocationIssue(
        '未获定位权限，可手动搜索站点',
        settings: permission == LocationPermission.deniedForever,
      );
    }
  }

  @override
  Future<Stream<RideFix>> watchRide({required bool requestPermission}) async {
    await _check(requestPermission);
    // No background service or stored location history.
    return Geolocator.getPositionStream(
      locationSettings: AndroidSettings(
        forceLocationManager: true,
        accuracy: LocationAccuracy.high,
        intervalDuration: const Duration(seconds: 3),
        distanceFilter: 0,
      ),
    ).map(
      (p) =>
          RideFix(GeoPoint(p.latitude, p.longitude), p.timestamp, p.accuracy),
    );
  }

  @override
  Future<GeoPoint> locate({required bool requestPermission}) async {
    await _check(requestPermission);
    final settings = defaultTargetPlatform == TargetPlatform.android
        ? AndroidSettings(
            forceLocationManager: true,
            accuracy: LocationAccuracy.high,
            timeLimit: const Duration(seconds: 14),
          )
        : const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 14),
          );
    final position = await Geolocator.getCurrentPosition(
      locationSettings: settings,
    );
    return GeoPoint(position.latitude, position.longitude);
  }
}

Future<bool> openLocationSettings() => Geolocator.openAppSettings();
