enum ChipSetAction {
  // general
  changeLayout,
  select,
  selectAll,
  selectNone,
  // browsing
  searchCollection,
  toggleTitleSearch,
  createGroup,
  createAlbum,
  createVault,
  // browsing or selecting
  map,
  slideshow,
  stats,
  // selecting (single/multiple filters)
  delete,
  remove,
  hide,
  pin,
  unpin,
  group,
  lockVault,
  showCountryStates,
  showCollection,
  // selecting (single filter)
  rename,
  setCover,
  configureVault,
}

class ChipSetActions {
  static const appBarGeneral = <ChipSetAction>[
    .changeLayout,
    .select,
    .selectAll,
    .selectNone,
  ];

  // `null` items are converted to dividers
  static const appBarItemBrowsing = <ChipSetAction?>[
    .toggleTitleSearch,
    .searchCollection,
    null,
    ..._contextBrowsing,
    null,
    ..._filterCreation,
  ];

  // `null` items are converted to dividers
  static const appBarTvItemSelecting = <ChipSetAction?>[
    .showCollection,
    .showCountryStates,
    .setCover,
    .pin,
    .unpin,
    .hide,
    null,
    ..._contextBrowsing,
  ];

  // `null` items are converted to dividers
  static const bottomBarSelecting = <ChipSetAction?>[
    .showCollection,
    .showCountryStates,
    .setCover,
    .pin,
    .unpin,
    .group,
    .hide,
    null,
    .delete,
    .remove,
    .rename,
    null,
    .configureVault,
    .lockVault,
  ];

  static const _contextBrowsing = <ChipSetAction>[
    .map,
    .slideshow,
    .stats,
  ];

  static const _filterCreation = <ChipSetAction>[
    .createAlbum,
    .createVault,
  ];

  static const browsingQuickActions = <ChipSetAction>[
    .searchCollection,
  ];

  static const selectionQuickActions = <ChipSetAction>[
    .setCover,
    .pin,
    .unpin,
    .showCollection,
  ];
}
