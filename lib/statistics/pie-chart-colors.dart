import 'package:community_charts_flutter/community_charts_flutter.dart'
    as charts;

/// Returns [count] colors for the slices of a pie chart drawn with the default
/// palette.
///
/// Material's ordered palettes only ship 11 base hues. A chart can show more
/// slices than that (especially with "All" selected), so once the hues run out
/// they repeat with darker and lighter shades instead of indexing past the end
/// of the palette.
List<charts.Color> defaultPieChartColors(int count) {
  if (count <= 0) return <charts.Color>[];
  final palettes = charts.MaterialPalette.getOrderedPalettes(11);
  final List<charts.Color> colors = <charts.Color>[];
  for (var i = 0; i < count; i++) {
    final charts.Color base = palettes[i % palettes.length].shadeDefault;
    switch (i ~/ palettes.length % 5) {
      case 0:
        colors.add(base);
        break;
      case 1:
        colors.add(base.darker);
        break;
      case 2:
        colors.add(base.lighter);
        break;
      case 3:
        colors.add(base.darker.darker);
        break;
      default:
        colors.add(base.lighter.lighter);
        break;
    }
  }
  return colors;
}
