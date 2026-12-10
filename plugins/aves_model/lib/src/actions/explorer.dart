enum ExplorerAction {
  addShortcut,
  setHome,
  hide,
  map,
  slideshow,
  stats,
}

class ExplorerActions {
  // `null` items are converted to dividers
  static const appBarItemBrowsing = <ExplorerAction?>[
    .map,
    .slideshow,
    .stats,
    null,
    .hide,
    .addShortcut,
    .setHome,
  ];
}
