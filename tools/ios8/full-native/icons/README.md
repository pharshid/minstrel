# Interface icons

The SVG files in `tabler/` are unmodified icons from Tabler Icons v3.62.0, MIT License.

Upstream: https://github.com/tabler/tabler-icons/tree/v3.62.0

The set was chosen for its 24-point grid and 2-point strokes, which land on whole pixels of the 1x iPad mini display, and for its matching 15-second and 30-second skip icons. `make-icons.py` converts the files to `RBIconPaths.h`; `build.py` checks that the header is current and copies the license into the app.

`follow` and `follow-off` both come from `current-location`. The first fills its center circle and the second omits it, so the state does not depend on color.
