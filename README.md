# Chess Board Warning

Click a piece and hover over the square you have in mind. If you’re about to lose a piece or miss a mate in one, this Mac menu bar app may ask you to take another look. It never suggests a move or blocks your click.

<picture>
  <source media="(max-width: 600px)" srcset="Documentation/reminder-mobile.svg">
  <img src="Documentation/reminder.svg" width="100%" alt="Illustration of a knight and the reminder “Double-check your intended move” next to the board.">
</picture>

**I recommend using this only for offline practice.** Even a small hint can change how you play. An engine checks your move, so the reminder can count as outside assistance. You’re responsible for how you use the app and for following the rules of your platform or tournament.

## Build on a Mac

You’ll need macOS 14 or later and a recent version of Xcode with support for Icon Composer files. This build was tested with Xcode 27.

```sh
git clone https://github.com/iamducnhat/ChessBoardWarning.git
cd ChessBoardWarning
./build-app.sh
open "dist/Chess Board Warning.app"
```

The first build downloads [Stockfish 19](App/Stockfish/LICENSE-AND-SOURCE.md) and verifies the archive’s SHA-256 checksum. After that, the app can run offline. The script signs the app locally. If you use a signing certificate, set `CODE_SIGN_IDENTITY` to the same identity each time you rebuild.

## Try a move

1. Click the checkerboard in the menu bar. Choose **Allow Screen Recording…** and follow the macOS prompt. If you’ve dismissed it, choose **Open Screen Recording Settings…**.
2. Open a practice board and keep all 64 squares visible. **Playing as → Automatic** assumes you’re playing the side at the bottom. Choose **White** or **Black** to override it.
3. Click and release one of your pieces. Rest the pointer over a possible destination. The menu bar shows the two squares, for example `f3 → e5`. Those are the squares you picked.
4. If **Double-check your intended move** appears, take a moment to look at the position. Move the pointer away to dismiss the reminder. Click the same piece to deselect it.

Choose **Pin readout** or drag the checkerboard icon onto the screen to keep the coordinates beside your board. The panel remembers where you left it. If the menu bar is crowded, reopen the running app from Finder to bring the panel back.

Turn off **Hover reminders** to keep just the readout. Choose **Pause detection** to stop scanning, then **Resume detection** when you want to continue.

## What the app can see

The app uses ScreenCaptureKit to look for the largest fully visible 2D board across your displays. If two boards are the same size, it picks the one on the left. It monitors left clicks and the pointer to work out which squares you’re considering. Screen images stay in memory on your Mac. Stockfish runs locally as a separate process.

A clear board at the starting position gives the app a chance to learn the pieces. It can also start midgame, but a single image can’t tell it whose turn it is, whether castling is still legal or whether an en passant capture is available. Your selection tells it which side to check. A hover alone can’t tell it which piece you’ll promote to.

The reminder can arrive too late if you click straight away. Small boards, blur and unfamiliar piece sets can also confuse the reader. Silence doesn’t mean a move is safe.

## Run the tests

After the build, run the suite with the same Stockfish executable the app uses.

```sh
CHESSBOARD_TEST_ENGINE="$PWD/.build/stockfish-runtime/stockfish" xcrun swift test -c release
```

Without `CHESSBOARD_TEST_ENGINE`, the suite skips the Stockfish integration test. The [test boards](Tests/Fixtures/README.md) and the two bundled templates are drawn by [a Python script](Tools/generate_boards.py). Run the suite in a graphical macOS session for the floating panel tests. You don’t need Python or Screen Recording permission.
