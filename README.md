<p align="center">
  <img src="Bookmarkd/Assets.xcassets/AppIcon.appiconset/Bookmarkd%20logo.png" width="128" alt="Bookmarkd app icon">
</p>

<h1 align="center">Bookmarkd</h1>

<p align="center">
  An iOS app for people who want to read more than they actually do.<br>
  Keep your books on one shelf, read your own EPUBs and PDFs, and find out where to get the rest.
</p>

<p align="center">
  <img src="docs/screenshots/home.png" width="24%" alt="Home, showing one book on a background coloured to match its cover">
  <img src="docs/screenshots/detail.png" width="24%" alt="A book's own page">
  <img src="docs/screenshots/reader.png" width="24%" alt="The reader, open on a chapter">
  <img src="docs/screenshots/shelf.png" width="24%" alt="The shelf, with books in different states">
</p>

## What it does

**Books that feel like books.** Every book is a 3D object. It tilts as you move your phone, you can turn it around with a finger, and it opens into the page you're reading. Each screen takes its colours from the cover, and the same book flies between Home, your shelf, search and its own page.

**Reads your EPUBs and PDFs.** Add a file from Files, or open one in Bookmarkd from another app. The reader has three themes (Paper, Parchment and Night), six typeface choices including OpenDyslexic, adjustable text size and spacing, and paged or scrolling layouts. It remembers your place.

**Turns PDFs into real, resizable text.** Bookmarkd converts a PDF to an EPUB on your device, using text recognition for scanned pages. It's all or nothing: the text version only appears once it's finished and the reader has opened it. The original PDF is always kept. PDFs that are mostly pictures, or whose owner has turned off copying, open as they are.

**Times your reading.** Start a session, lock your phone and read a paper book. When you stop, tell it your page or skip the question. Time in the built-in reader is logged for you.

**Finds you a copy.** Search by title, author or ISBN, then see where to get the book:

| | Where |
|---|---|
| Free | Project Gutenberg, Standard Ebooks |
| Borrow | Internet Archive |
| Buy | Searches on Amazon.in, Flipkart and QuickCompare |

Free results are checked against the book's title and author, so you don't get a different book. The shops are currently Indian ones, and there are no affiliate links.

**Keeps your data yours.** There's no account, no ads and no tracking. Your shelf, sessions and books are stored on your device. Bookmarkd goes online to look up books, covers and places to get them.

## Building it

You need Xcode 27 (developed with 27.3). The app runs on iOS 18 and later, on iPhone and iPad.

> [!IMPORTANT]
> A fresh clone doesn't build yet. Bookmarkd uses newer parts of [Aesthetics](https://github.com/atpugvaraa/Aesthetics), my UI package, that aren't published there yet.

Aesthetics is a local package, so the two repositories need to sit like this:

```
Swift/
├── Packages/
│   └── Aesthetics/
└── SwiftUI/
    └── Bookmarkd/
```

Open `Bookmarkd.xcodeproj`, choose your own team under Signing & Capabilities if you're using a real device, and run. Xcode fetches the other packages and asks you to trust their macros the first time.

To run the tests from the command line:

```bash
xcodebuild test -project Bookmarkd.xcodeproj -scheme Bookmarkd \
  -destination 'platform=iOS Simulator,name=iPhone 17' -skipMacroValidation
```

The test target needs an iOS 27 simulator. `-skipMacroValidation` skips the macro trust prompt, which can't appear on the command line.

## How it's put together

It's SwiftUI, with all state in [The Composable Architecture](https://github.com/pointfreeco/swift-composable-architecture).

| Folder | What's in it |
|---|---|
| `Bookmarkd/App` | The root feature and the tab bar |
| `Bookmarkd/Features` | Home, Shelf, Search, book pages and reading sessions |
| `Bookmarkd/Reader` | Importing files, converting PDFs and the reading screen |
| `Bookmarkd/Sources` | Finding copies, and checking they're the right book |
| `Bookmarkd/Clients` | Open Library |
| `Bookmarkd/Design` | The 3D book, cover colours and type |
| `BookmarkdTests` | Tests, written with Swift Testing |

The shelf is one shared value saved as JSON, so a change on any screen shows up on all of them.

## Credits

Bookmarkd is built on:

- [Readium](https://github.com/readium/swift-toolkit), which opens and displays the books
- [The Composable Architecture](https://github.com/pointfreeco/swift-composable-architecture) by Point-Free
- [Portal](https://github.com/Aeastr/Portal) by Aether, for books that fly between screens
- [Kingfisher](https://github.com/onevcat/Kingfisher), for covers
- [Basteleur](https://velvetyne.fr/fonts/basteleur/) by Keussel, from Velvetyne, under the SIL Open Font License

Book data and covers come from [Open Library](https://openlibrary.org), and free books from [Gutendex](https://gutendex.com) and [Standard Ebooks](https://standardebooks.org).

This product includes software developed by the "Marcin Krzyzanowski" (http://krzyzanowskim.com/).

## Licence

Copyright © 2026 Aarav Gupta

Bookmarkd is free software under the [GNU General Public License v3.0](LICENSE). You can use, study, change and share it, and if you distribute a version of it, you have to share that version's source under the same licence. It comes with no warranty.

The packages and the font listed above keep their own licences.
