part of '../chelaile.dart';

/// A missing description is common even on routes with mixed fleets.
enum VehicleDeck {
  unknown(''),
  single('单层'),
  doubleDeck('双层');

  const VehicleDeck(this.label);
  final String label;
}

class VehicleFeatures {
  final VehicleDeck deck;

  /// Distinct passenger-facing labels, including the deck when known.
  final List<String> labels;

  /// Preserve provider codes without inventing meanings for undocumented values.
  final int? capacity, airStatus, acBus, descriptionIcon;
  const VehicleFeatures({
    this.deck = VehicleDeck.unknown,
    this.labels = const [],
    this.capacity,
    this.airStatus,
    this.acBus,
    this.descriptionIcon,
  });

  factory VehicleFeatures.fromJson(Json data) {
    final tags = <String>{};
    final decks = <VehicleDeck>{};
    void read(Object? field) {
      if (field is List) {
        for (final value in field) {
          read(value);
        }
        return;
      }
      if (field is Json) {
        final title = _s(field['title']);
        if (title.isNotEmpty) {
          read(title);
        } else {
          final icon = _s(field['imageUrlKey']);
          if (icon == '双层' || icon == '单层') read(icon);
        }
        return;
      }
      if (field is! String) return;
      for (final part in field.split(RegExp(r'[、,，;；|·/\n]+'))) {
        final value = part.trim();
        if (value.isEmpty ||
            value == '-' ||
            value == 'null' ||
            num.tryParse(value) != null) {
          continue;
        }
        final kind = switch (value) {
          '双层' ||
          '双层车' ||
          '双层巴士' ||
          '双层公交' ||
          '双层公交车' ||
          '雙層' ||
          '雙層巴士' => VehicleDeck.doubleDeck,
          '单层' ||
          '单层车' ||
          '单层巴士' ||
          '单层公交' ||
          '单层公交车' ||
          '單層' ||
          '單層巴士' => VehicleDeck.single,
          _ => VehicleDeck.unknown,
        };
        if (kind != VehicleDeck.unknown) {
          decks.add(kind);
        } else {
          tags.add(value);
        }
      }
    }

    read(data['busDescList']);
    read(data['busTagList']);
    read(data['busDesc']);
    read(data['busDescOnLine']);
    read(data['busModel']);
    read(data['busType']);
    final deck = decks.length == 1 ? decks.single : VehicleDeck.unknown;
    return VehicleFeatures(
      deck: deck,
      labels: List.unmodifiable([
        if (deck != VehicleDeck.unknown) deck.label,
        ...tags,
      ]),
      capacity: _i(data['capacity']),
      airStatus: _i(data['airStatus']),
      acBus: _i(data['acBus']),
      descriptionIcon: _i(data['busDescIcon']),
    );
  }
}
