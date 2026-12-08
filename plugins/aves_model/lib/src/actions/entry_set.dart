enum EntrySetAction {
  // general
  changeLayout,
  select,
  selectAll,
  selectNone,
  // browsing
  searchCollection,
  toggleLayoutBar,
  toggleTitleSearch,
  addDynamicAlbum,
  addShortcut,
  setHome,
  emptyBin,
  // browsing or selecting
  map,
  slideshow,
  stats,
  // selecting
  rescan,
  share,
  delete,
  restore,
  copy,
  move,
  rename,
  toggleFavourite,
  // selecting / export
  convert,
  copyToClipboard,
  exportGpx,
  // selecting / edit
  rotateCCW,
  rotateCW,
  flip,
  editDate,
  editLocation,
  editTitleDescription,
  editRating,
  editTags,
  removeMetadata,
  // fab
  pickCollectionFilters,
  pickMultipleMedia,
}

class EntrySetActions {
  static const appBarGeneral = <EntrySetAction>[
    .changeLayout,
    .select,
    .selectAll,
    .selectNone,
  ];

  // `null` items are converted to dividers
  static const appBarItemBrowsing = <EntrySetAction?>[
    .toggleLayoutBar,
    .toggleTitleSearch,
    .searchCollection,
    null,
    ..._contextBrowsing,
    null,
    ..._filterExport,
    null,
    .emptyBin,
  ];

  // `null` items are converted to dividers
  static const appBarMobileItemSelecting = <EntrySetAction?>[
    .toggleLayoutBar,
    .toggleTitleSearch,
    .searchCollection,
    null,
    ..._contextBrowsing,
  ];

  // `null` items are converted to dividers
  static const appBarTvItemSelecting = <EntrySetAction?>[
    .share,
    .toggleFavourite,
    null,
    ..._contextBrowsing,
  ];

  // `null` items are converted to dividers
  static const bottomBarSelecting = <EntrySetAction?>[
    .share,
    .delete,
    .copy,
    .move,
    .rename,
    .toggleFavourite,
    .rescan,
    .restore,
    // export and editing actions are in their subsections
  ];

  static const _contextBrowsing = <EntrySetAction>[
    .map,
    .slideshow,
    .stats,
  ];

  static const _filterExport = <EntrySetAction>[
    .addDynamicAlbum,
    .addShortcut,
    .setHome,
  ];

  static const _orientationEdition = <EntrySetAction>[
    .rotateCCW,
    .rotateCW,
    .flip,
  ];

  static const metadataEdition = <EntrySetAction>[
    .editDate,
    .editLocation,
    .editTitleDescription,
    .editRating,
    .editTags,
    .removeMetadata,
  ];

  static const mediaExport = <EntrySetAction>[
    .convert,
    .copyToClipboard,
    .exportGpx,
  ];

  static const fab = <EntrySetAction>[
    .pickCollectionFilters,
    .pickMultipleMedia,
  ];

  // quick action editor options

  // exclude bin related actions
  static const collectionEditorBrowsing = <EntrySetAction>[
    // only available as a quick action
    .selectAll,
    .toggleLayoutBar,
    .toggleTitleSearch,
    .searchCollection,
    ..._contextBrowsing,
  ];

  // exclude bin related actions
  static const collectionEditorSelectionRegular = <EntrySetAction>[
    .share,
    .delete,
    .copy,
    .move,
    .rename,
    .toggleFavourite,
    ...mediaExport,
    ..._contextBrowsing,
    .selectAll,
    // editing actions are in their subsection
  ];

  static const collectionEditorSelectionEdit = <EntrySetAction>[
    ..._orientationEdition,
    ...metadataEdition,
  ];
}
