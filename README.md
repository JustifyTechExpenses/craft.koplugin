# Craft notes for KOReader

Browse, read, search and edit your [Craft](https://www.craft.do) notes on an
e-ink reader running [KOReader](https://koreader.rocks), and add handwritten
pages with the pen.

This is an unofficial add-on. It is not made or endorsed by Craft or by the
KOReader project.

## What it does

- **Browse** your Craft folders and daily notes. Sort by last edited (the
  default), date created or title.
- **Search** the text of all notes or of one folder. A result opens at the
  matching place.
- **Read** notes in a view made for e-ink, with five text sizes.
- **Edit** by tapping a paragraph: change it, tick off a task, or add text or
  handwriting directly below it.
- **Add** text or a handwritten page to the end of a note.
- **Create** new notes.
- **Tasks:** see what is due today, upcoming, in the inbox and completed. Tick
  tasks off, edit them, set their date and add new ones.
- **Pin** notes to the top of the list.
- **Read offline:** every note you open is kept on the device.

It never deletes anything in Craft.

## What it does not do

- Delete, move or rename notes, folders or tasks.
- Set deadlines, repeats or reminders on tasks.
- Edit pictures, tables, code blocks or drawings made in Craft.
- Turn handwriting into text. A handwritten page arrives in Craft as a picture
  and cannot be changed afterwards.
- Show the notes you starred in Craft. Craft's API does not say which they are,
  so pins are separate and stay on your reader.
- Reproduce Craft's layout. Complex content looks simpler or shows as a
  placeholder.
- Save changes while offline. Unsent typing and handwriting are kept until you
  send them.

## Requirements

| | |
|---|---|
| Reader | Developed and tested on a first-generation **Kindle Scribe** (firmware 5.19.6). Other devices are untested. |
| KOReader | Tested with **v2026.07.2**. |
| Craft | An API connection (see below). |
| Network | Wi-Fi, except for reading saved notes. |

Browsing, reading and typing use ordinary KOReader features, so they may work on
other devices. Handwriting was built for the Scribe's pen.

Getting KOReader onto a Kindle requires a jailbreak, which is not covered here
and is at your own risk.

## Installation

### 1. Copy the add-on

Download this repository (**Code → Download ZIP**) and unpack it. Rename the
folder to exactly `craft.koplugin`, then copy it into KOReader's `plugins`
folder:

```text
koreader/
└── plugins/
    └── craft.koplugin/
        ├── main.lua
        └── …
```

### 2. Create a connection in Craft

In the Craft app, open **Connections** in the sidebar (it may be called
**Imagine**) and add an **API** connection. The names of the options may differ
slightly between Craft versions.

| Setting | Choose |
|---|---|
| What to connect | **All Documents** for folders, search across everything, new notes and tasks. **Selected Documents** also works, for reading and editing only those, without folders or new notes; tasks have not been tried with it. |
| Permission | **Read and write** |
| Access mode | **API Key**. Do not use *Public*, where the address alone gives access. |

Copy the connection's **URL**, then create an **API key** and copy that too.

### 3. Add the connection file

Make a plain text file called `craft-connection.txt` with those two values (see
[`craft-connection.example.txt`](craft-connection.example.txt)):

```text
CRAFT_API_URL=https://connect.craft.do/links/YOUR-CONNECTION/api/v1
CRAFT_API_KEY=YOUR-API-KEY
```

Copy it to `koreader/settings/craft-connection.txt` on your reader, and restart
KOReader.

## Using it

Open **Craft notes** from KOReader's **Tools** menu. Some interface add-ons move
menu entries. You can also assign **Craft notes** to a gesture in KOReader's
gesture settings.

### The list

| Action | Result |
|---|---|
| Tap a folder or note | Open it |
| Hold a note | Pin or unpin it |
| **Search…** | Search all notes, or the folder you are in |
| **New note** | Create a note in this folder (at the top level: in Unsorted) |
| Menu button, top left | Search, new note, sort order, update from Craft, save for offline reading |

Search looks for the words you type as one phrase.

### Tasks

Open **Tasks** in the list. It holds **Today and overdue**, **Upcoming**,
**Inbox** (open tasks) and **Completed** (the latest 200).

| Action | Result |
|---|---|
| Tap a task | **Tick off** or **Untick**, **Edit**, **Date…**, and **Open note** for a task that lives in a note |
| **New task** | Add a task to the inbox. From *Today and overdue* it gets today's date, from *Upcoming* tomorrow's. |
| **Date…** | Today, tomorrow, a typed date such as `24.12.` or `2026-12-24`, or remove the date |

Open tasks inside notes that have no date are not collected in these lists; tick
them in their note.

### A note

| Action | Result |
|---|---|
| Swipe, or ◀ ▶ | Turn pages |
| Tap a paragraph | **Edit**, **Tick off** a task, **Add text below**, **Handwrite below** |
| Tap a picture | View it, or add something below it |
| **Add text** / **Handwrite** | Add to the end of the note |
| **Reload** | Fetch the note again |
| ☆ | Pin the note |
| **Aa** | Change the text size |

Text is edited as Markdown. One edit changes one paragraph. If that paragraph
was changed in Craft in the meantime, nothing is overwritten and your version is
kept.

### Handwriting

Write with the pen; the eraser removes whole strokes. **Undo** and **Clear** do
what they say. **Close** keeps the page for later, and **Send to Craft** adds it
to the note as a picture.

## Privacy and security

- The add-on talks to the address in your connection file. Pictures in your
  notes are downloaded from the addresses Craft gives for them, without your key.
- **Your API key is stored as plain text** on the reader. Anyone who can read the
  device's storage, over USB or SSH for example, can use it. Connect only what
  you need, and delete the key in Craft if the reader is lost.
- Copies of notes and pictures, lists, pins and unsent drafts are stored
  unencrypted in `koreader/craft/`.
- Never commit or share your `craft-connection.txt`.

To remove everything, delete `koreader/plugins/craft.koplugin`, `koreader/craft`
and `koreader/settings/craft-connection.txt`, and delete the connection in Craft.

## Troubleshooting

| Message or problem | What to check |
|---|---|
| Connection file not found | The file's name and place: `koreader/settings/craft-connection.txt` |
| Craft refused the connection (401 or 403) | The key, and that the access mode is *API Key* |
| This Craft connection cannot create notes | New notes need an *All Documents* connection with read and write access |
| Craft is temporarily unavailable (502, 503, 504) | Wait a minute. Reading is retried automatically; changes are never sent twice on their own. |
| A change failed | Look in Craft before sending again: it may have arrived |
| "Craft notes ran into an error" | See `koreader/crash.log`. Check it for personal content before sharing it. |

Known limitation: KOReader's screenshot gesture does not work on the handwriting
page.

## Languages

The add-on follows KOReader's language setting. It includes **English** and
**German**.

To add a language, copy [`l10n/de.lua`](l10n/de.lua), name it after KOReader's
language code (`fr.lua`, `pt_BR.lua`, …) and translate the right-hand side. Texts
you leave out appear in English, or in KOReader's own translation where it has
one.

## Development

| File | Contents |
|---|---|
| `main.lua` | Menu entry, lists, search and all actions |
| `view.lua` | The page-by-page note view |
| `tasks.lua` | Task lists and actions |
| `canvas.lua`, `ink.lua`, `penbridge.lua` | Handwriting |
| `api.lua` | Craft API client |
| `editor.lua` | Changes to notes, each read back to verify it |
| `render.lua` | Craft blocks to displayable elements |
| `store.lua` | Saved copies, pins and drafts |
| `order.lua` | Sorting and dates |
| `i18n.lua`, `l10n/` | Translations |

The tests replace KOReader with stand-ins: they start no device code and use no
network. Run them with any LuaJIT, such as the one included with KOReader:

```bash
cd /path/to/koreader
./luajit /path/to/craft.koplugin/tests/run.lua
```

They do not cover the real widgets, the pen or Craft itself, so try changes on a
device with a note you can afford to lose.

### Notes on Craft's API

Observed while building this, in case it saves you time:

- Listing a folder returns only the notes directly in it, not those in its
  subfolders.
- A connection for selected documents has no folder list (404) and cannot create
  documents.
- Search matches several words as one phrase.
- A task's text is returned with a `- [ ]` checkbox and can be updated with or
  without it. Sending `scheduleDate: null` removes the date.
- The `inbox` task list includes completed tasks, and `logbook` can contain open
  ones.
- A changed text block must remain a single block, and a literal `<` must be sent
  as `\<`.

## Credits and licence

Released under the [MIT licence](LICENSE). The pen handling is adapted from
[pierspad/notebook.koplugin](https://github.com/pierspad/notebook.koplugin); see
[THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).

This software changes your notes. It is provided without warranty; keep backups
of anything important.
