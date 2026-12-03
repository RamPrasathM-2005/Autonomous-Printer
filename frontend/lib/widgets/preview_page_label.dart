/// Label for the preview's page navigator.
///
/// When the page number matches its place in the selection (all pages, or a
/// range starting at page 1) one number is enough: "Page 3 of 72 selected".
/// Otherwise both are shown: "Page 9 · 2 of 4 selected".
String previewPageLabel(int page, int position, int selectedCount) =>
    page == position
    ? 'Page $page of $selectedCount selected'
    : 'Page $page \u00B7 $position of $selectedCount selected';
