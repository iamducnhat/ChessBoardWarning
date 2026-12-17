# Generated board fixtures

Every image in this directory is rendered from original geometric outlines in
`Tools/generate_boards.py`. The renderer also generates the two training boards
in `Sources/BoardVision/Resources`. No screenshots, fonts, or external artwork
are used.

## Regenerate

Install Python 3 and Pillow, then run from the package root.

```sh
python3 Tools/generate_boards.py --output .
```

The output directory may also point to a temporary directory to compare the
generated files without changing the checked-in assets.

## Fixture coverage

- `Classic` contains the opening, selection and legal-move dots, successive
  moves, selection over a previous move, and deselection.
- `Walnut` contains a midgame with the same highlight color on the selected
  pawn and the previous move. Its companion removes the selection and dots
  while preserving the previous move.
- `Midgame` contains independent positions for cold-start tactical tests.
  The positions and intended move pairs are listed in the renderer.

The board palettes and piece proportions differ between the two themes.
Regression tests exercise recognition, orientation, and selection separately
from tactical analysis.
