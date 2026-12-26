<p align="center">
  <img src="assets/Jigsaw-Catalogue.png" alt="Jigsaw Catalogue icon" width="128">
</p>

# Jigsaw Catalogue

Keep track of a jigsaw collection: pictures, pieces, done or not done, lent out and wish list.

![Version](https://img.shields.io/badge/version-v1.04-blue) ![Platform](https://img.shields.io/badge/platform-Windows-0078D6) ![PowerShell](https://img.shields.io/badge/PowerShell-5.1-5391FE) ![Licence](https://img.shields.io/badge/licence-MIT-green) ![Last commit](https://img.shields.io/github/last-commit/jason4bury/Jigsaw-Catalogue)

## ✨ Features

Jigsaw Catalogue is a PowerShell/WPF tool that keeps a list of a jigsaw puzzle collection, with a picture of each box, and shows at a glance which ones have been done, which are lent out and which are still on the wish list.

- **Pictures or a list**: every jigsaw as a picture of its box, or as a compact list. Pictures are dragged in, chosen, or pasted from a web page.
- **The details that matter**: name, maker, pieces (500, 1000, 1500, 2000 a click away, or anything like *2 x 1000*), where it's kept and notes.
- **Done**: tick one off with the date it was finished. **Lent out**: who has it, and **Back home** when it's returned. **Wish list**: the ones you haven't got yet, and **Got it** when you have.
- **Tabs** for My jigsaws, Not done yet, Done, Lent out, Wish list and All, each with a count. **Find** with **Clear**, pick a maker, and sort by name, maker, pieces, done most recently or added most recently.
- **Pick one for me** chooses a jigsaw at random from the ones at home that haven't been done.
- **Import a list you already have**: an Access database (pictures stored inside it come out too), an Excel workbook or a CSV file. It works out which column is which from the headings, finds the pictures, shows what it found before anything is added, and skips jigsaws already there.
- **Export** to a spreadsheet (CSV that opens in Excel) or a single web page with pictures, ready to print or send.
- **Backups**: the whole catalogue and its pictures in one zip, and put back in one go.
- Remembers the window's size and place; light and dark looks (or follow Windows), Help and an About box.

## 🖼️ Screenshots

![Jigsaw Catalogue main window](docs/screenshots/main-window.png)

## 📋 Requirements

- Windows 10 or 11.
- Windows PowerShell 5.1 (built into Windows) with .NET Framework 4.7.2 or later.
- Only for importing Access databases or Excel workbooks: Microsoft's Access Database Engine, which comes with Microsoft Office (or the free [Microsoft Access Database Engine 2016 Redistributable](https://www.microsoft.com/en-us/download/details.aspx?id=54920)). CSV files and everything else work without it.

## 📦 Installation

1. Download `Jigsaw-Catalogue-v1.04.zip` from the [latest release](../../releases/latest) and unzip it wherever you like to keep it.
2. Double-click **Jigsaw Catalogue.cmd** in the unzipped folder. It makes a **Jigsaw Catalogue** shortcut there and in the Start menu, and starts the tool. From then on, use the shortcut, the Start menu or a pinned taskbar button.

Nothing is installed and no Windows settings are changed. The shortcut runs the script with PowerShell's execution policy bypassed for that run only.

**From the repo:** clone it and double-click **Start Jigsaw Catalogue.cmd**.

### Why no exe

Home tools used to ship as PS2EXE exes, and antivirus programs (ESET among them) kept flagging those exes as generic trojans by mistake. A plain script and a shortcut give the same one-click start without the false alarms, and you can read exactly what runs.

### Build a release

Double-click **Build.cmd** in the repo folder. It reads `build.json`, checks every script for syntax errors and that `$script:AppVersion` matches the newest `CHANGELOG.md` entry, runs PSScriptAnalyzer if it's installed, copies the release files into `..\Builds\Jigsaw Catalogue v<version>\`, zips that folder for the GitHub release, refreshes `..\Builds\Jigsaw Catalogue.lnk` (what the Home Launcher starts) and scans the result with ESET's command-line scanner if it's installed.

## 🚀 Usage

1. Start Jigsaw Catalogue (the shortcut, the Start menu, or **Jigsaw Catalogue.cmd**).
2. Press **Add jigsaw** (Ctrl+N) to add one, or **Import...** to bring in a list you already keep in Access, Excel or a CSV file.
3. Click a jigsaw to see it large on the right, then **Mark as done**, **Lend...**, **Edit...** or **Remove**.
4. Use the tabs, **Find** and the maker list to narrow it down, and **Export...** for a spreadsheet or a web page to print.
5. **Backup...** now and then keeps a copy of everything in one zip.

## ⚙️ Configuration

**Where settings live:** everything Jigsaw Catalogue stores is in `%APPDATA%\Jigsaw Catalogue\`. It stays on your PC and is never inside the repo or the `Builds\` folder, so rebuilding or updating can't touch it.

- `catalogue.json`: the jigsaws. `catalogue.previous.json` is the copy from before the last start, just in case.
- `Pictures\`: a copy of each jigsaw's picture (made smaller if it's very big), so the originals can be moved or deleted.
- `Backups\`: the catalogue as it was before a backup was put back.
- `settings.json`: the window, the look, the view and the sort.
- `Jigsaw Catalogue.log`: imports, and anything that went wrong.

## 📝 Changelog

See [CHANGELOG.md](CHANGELOG.md).

## 📄 Licence

[MIT](LICENSE). Copyright (c) 2026 Jason Rhodes.

Created by Jason Rhodes, built with Claude (Anthropic).
