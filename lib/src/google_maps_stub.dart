// Stub implementations for Google Maps on web
import 'package:flutter/material.dart';

class LatLng {
  final double latitude;
  final double longitude;

  LatLng(this.latitude, this.longitude);
}

class CameraPosition {
  final LatLng target;
  final double zoom;

  CameraPosition({required this.target, required this.zoom});
}

class Marker {
  final MarkerId markerId;
  final LatLng position;

  Marker({required this.markerId, required this.position});
}

class MarkerId {
  final String value;

  const MarkerId(this.value);
}

class GoogleMapController {}

typedef MapCreatedCallback = void Function(GoogleMapController controller);

class GoogleMap extends StatelessWidget {
  final CameraPosition initialCameraPosition;
  final Set<Marker> markers;
  final MapCreatedCallback? onMapCreated;

  const GoogleMap({
    Key? key,
    required this.initialCameraPosition,
    this.markers = const {},
    this.onMapCreated,
  }) : super(key: key);

  @override
  Widget build(BuildContext context) {
    return Container(
      color: Colors.grey[300],
      child: const Center(
        child: Text('Google Maps not available on web'),
      ),
    );
  }
}
