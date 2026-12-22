part of 'main.dart';

class CityPicker extends StatefulWidget {
  final TransitModel model;
  const CityPicker({super.key, required this.model});
  @override
  State<CityPicker> createState() => _CityPickerState();
}

class _CityPickerState extends State<CityPicker> {
  String filter = '';
  String? province;
  bool refreshing = false;
  bool failed = false;
  @override
  void initState() {
    super.initState();
    refresh();
  }

  Future<void> refresh() async {
    setState(() {
      refreshing = true;
      failed = false;
    });
    try {
      await widget.model.reloadCities();
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => refreshing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cities = widget.model.cities;
    final provinces = cities.map((c) => c.province).toSet().toList();
    final visible = cities
        .where(
          (c) => filter.isNotEmpty
              ? c.matches(filter)
              : province != null
              ? c.province == province
              : c.hot,
        )
        .toList();
    final choices = <String?>[null, ...provinces];
    return Scaffold(
      appBar: AppBar(title: const Text('选择城市')),
      body: PageWidth(
        SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: TextField(
                  onChanged: (v) => setState(() => filter = v.trim()),
                  decoration: InputDecoration(
                    hintText: '城市、省份、拼音或首字母',
                    prefixIcon: const Icon(Icons.search),
                    filled: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(32),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              if (refreshing) const LinearProgressIndicator(minHeight: 2),
              if (failed)
                ListTile(
                  title: const Text('正在使用已保存的城市列表'),
                  trailing: TextButton(
                    onPressed: refresh,
                    child: const Text('重试'),
                  ),
                ),
              Expanded(
                child: Row(
                  children: [
                    if (filter.isEmpty)
                      Flexible(
                        flex: 4,
                        child: ColoredBox(
                          color: context.colors.surfaceContainerLow,
                          child: ListView.builder(
                            itemCount: choices.length,
                            itemBuilder: (context, i) => ListTile(
                              selected: province == choices[i],
                              selectedTileColor:
                                  context.colors.secondaryContainer,
                              selectedColor:
                                  context.colors.onSecondaryContainer,
                              title: Text(choices[i] ?? '热门城市'),
                              onTap: () =>
                                  setState(() => province = choices[i]),
                            ),
                          ),
                        ),
                      ),
                    Expanded(
                      flex: 7,
                      child: visible.isEmpty
                          ? const Center(child: Text('没有匹配的城市'))
                          : ListView.builder(
                              key: ValueKey('$province/$filter'),
                              itemCount: visible.length,
                              itemBuilder: (context, i) {
                                final city = visible[i];
                                final selected =
                                    city.id == widget.model.city.id;
                                return ListTile(
                                  title: Text(city.name),
                                  subtitle: filter.isNotEmpty
                                      ? Text(city.province)
                                      : null,
                                  selected: selected,
                                  trailing: selected
                                      ? const Icon(Icons.check)
                                      : null,
                                  onTap: () => Navigator.pop(context, city),
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
