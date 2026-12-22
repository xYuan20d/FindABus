# amap_kit_map_android 0.1.3

Local Android implementation from https://pub.dev/packages/amap_kit_map_android/versions/0.1.3 (MIT, see LICENSE).
Only the runtime sources and license are included. The standalone workspace flag is removed.
FindABus hides the stock zoom and location controls via AMap UiSettings in AmapMapController.
Pinch, pan and legal attribution remain in place. The application has no separate expand button.

For stable vehicle IDs, MarkersController reuses the current native marker and MarkerController linearly interpolates between reported coordinates. Identical positions are ignored. Removed markers and disposed maps cancel their animators. A new fix replaces an unfinished animation, starting from its current position.
