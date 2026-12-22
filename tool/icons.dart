// dart tool/icons.dart  (requires rsvg-convert from librsvg).
import 'dart:convert';
import 'dart:io';

void render(String svg, String path, int size) {
  final source = File('build/brand/source.svg')
    ..createSync(recursive: true)
    ..writeAsStringSync(svg);
  File(path).parent.createSync(recursive: true);
  final result = Process.runSync('rsvg-convert', [
    '-w',
    '$size',
    '-h',
    '$size',
    '-o',
    path,
    source.path,
  ]);
  if (result.exitCode != 0) throw StateError(result.stderr.toString());
}

void main() {
  const base = 'android/app/src/main/res';
  final svg = File('tool/brand/mark.svg').readAsStringSync();
  final logo = svg.substring(
    svg.indexOf('<g id="mark">'),
    svg.indexOf('</svg>'),
  );
  final background = svg.replaceFirst(logo, '');
  final header = svg.substring(0, svg.indexOf('<g id="background">'));
  final foreground =
      '$header<g transform="translate(11 11) scale(.78)">$logo</g></svg>';
  render(background, '$base/drawable-nodpi/app_icon_background.png', 432);
  render(foreground, '$base/drawable-nodpi/app_icon_foreground.png', 432);
  const densities = {
    'mdpi': 48,
    'hdpi': 72,
    'xhdpi': 96,
    'xxhdpi': 144,
    'xxxhdpi': 192,
  };
  final legacy = svg
      .replaceFirst(
        '</defs>',
        '<clipPath id="mask"><rect width="100" height="100" rx="23"/></clipPath></defs><g clip-path="url(#mask)">',
      )
      .replaceFirst('</svg>', '</g></svg>');
  for (final entry in densities.entries) {
    render(legacy, '$base/mipmap-${entry.key}/ic_launcher.png', entry.value);
  }
  const dir = 'ios/Runner/Assets.xcassets/AppIcon.appiconset';
  final contents = jsonDecode(File('$dir/Contents.json').readAsStringSync());
  for (final icon in contents['images']) {
    final size = double.parse(icon['size'].split('x').first);
    final scale = int.parse(icon['scale'][0]);
    render(svg, '$dir/${icon['filename']}', (size * scale).round());
  }
}
