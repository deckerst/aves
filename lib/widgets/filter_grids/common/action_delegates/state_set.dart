import 'package:aves/model/filters/covered/location.dart';
import 'package:aves/model/filters/filters.dart';
import 'package:aves/model/settings/settings.dart';
import 'package:aves/widgets/filter_grids/common/action_delegates/chip_set.dart';
import 'package:aves/widgets/filter_grids/states_page.dart';
import 'package:aves_model/aves_model.dart';

class StateChipSetActionDelegate(final Iterable<FilterGridItem<LocationFilter>> _items) extends ChipSetActionDelegate<LocationFilter> {
  @override
  Iterable<FilterGridItem<LocationFilter>> get allItems => _items;

  @override
  String get settingsRouteKey => StateListPage.routeName;

  @override
  SortFactor get sortFactor => settings.stateSortFactor;

  @override
  set sortFactor(SortFactor factor) => settings.stateSortFactor = factor;

  @override
  bool get sortReverse => settings.stateSortReverse;

  @override
  set sortReverse(bool value) => settings.stateSortReverse = value;
}
