# nvim

A [LazyVim](https://www.lazyvim.org) config. Catppuccin Mocha on a transparent
background, colors tracking a GoLand scheme; j/k swapped; comma as a second
leader. Languages via LazyVim extras (`lazyvim.json`: Go, Rust,
TypeScript, Zig, Gleam, C/C++, Python, Nix, JSON, YAML, TOML, Markdown,
Docker, plus Copilot, ESLint, Tailwind); Protobuf via buf
(`lua/plugins/proto.lua`).

## Layout

```
init.lua                 bootstrap
lua/config/              LazyVim hooks — kept thin, they wire lua/util/ to events/keys
  options.lua            vim options, root detection (cwd), snacks globals
  keymaps.lua            every custom mapping, grouped and described
  autocmds.lua           wires diagnostics, quit-with-explorer, autosave, scrolloff, sessions
lua/util/                feature logic, one module per feature
  editing.lua            indent a selection and keep it; leave insert mode without stepping back
  diagnostics.lua        gopls' shadowed-variable diagnostics don't render (the colour already says it)
  goto.lua               gd (definition, else usages popup) and gh (tagstack pop)
  symbols.lua            gs workspace symbol search minus the noise
  noise.lua              what counts as test/generated code (paths + rust treesitter)
  popup.lua              gk hover / ge diagnostics styling and <Esc> dismissal
  explorer.lua           sidebar open/focus/close helpers (snacks; a neo-tree backend is kept)
  autosave.lua           debounced normal-mode autosave, no formatting
  scroll.lua             'scrolloff' holds past the end of the buffer
  comment.lua            gc on a selection within a line: a block comment around it
  harpoon.lua            a harpoon jump from an empty buffer replaces it instead of adding a tab
  buffers.lua            what a placeholder buffer is (shared by harpoon and sessions)
  copilot.lua            the Copilot server behind a watchdog, orphans reaped at startup
  session.lua            a bare `nvim` restores the directory's session instead of the dashboard
lua/plugins/             one lazy.nvim spec per plugin (LazyVim merges them)
lua/benched/             shelved specs (neo-tree) — not imported, see its README
queries/<lang>/context.scm   treesitter-context: pin declarations only, not loops/ifs
tests/                   headless regression suite — tests/run.sh
```

Conventions: `lua/config/*` holds no logic — a mapping or autocmd calls into
`lua/util/`, where every function with a body lives. `lua/plugins/*` is one
lazy.nvim spec per plugin; a spec may build its own `opts`, but behaviour
behind a key still goes through `lua/util/`. Every mapping has a `desc`
(which-key and `<leader>sk` are the cheat sheet). Visual-mode maps use `x`,
not `v`. Formatting is stylua (`stylua.toml`), tests included.

## Custom keys

Navigation: `j`/`k` are swapped everywhere — motions, operators, picker
lists, `<C-j>`/`<C-k>` in pickers and terminals, `<C-w>j`/`<C-w>k`, `zj`/`zk`,
undotree's `J`/`K`; without a count they move by screen row in wrapped
text. `S-J`/`S-K` half page, `S-H`/`S-L` line start/end. `w`/`e`/`b` hop
alphanumeric words only (w back, e next start, b next end); `W`/`E`/`B`
likewise for WORDs. Operators keep Vim's word motions: `dw`/`cw` act
forward as they always have. Multiple cursors: `<C-j>`/`<C-k>` add one
above/below, `<M-S-l>`/`<M-S-n>` add the next/previous match of the word,
`<M-S-s>`/`<M-S-b>` skip it, `<M-S-h>` lets the last one go.

| key | does |
|---|---|
| `gd` | goto definition; on the definition itself, open its usages (one usage jumps straight there) |
| `gh` | back to where the last jump came from (tagstack): `gd`, a usages pick, a hover link, a flash `s` |
| `gs` / `g/` | workspace symbols / project grep (literal, no escaping) |
| `gk` / `ge` | hover docs / line diagnostics, in a cursor popup; `<Esc>` dismisses; `gd` inside the hover follows a link (file links jump there, https opens the browser) |
| `,a` / `,c` | toggle-focus / close the explorer sidebar |
| `,q` `,f` `,r` `,g` `,j` `,u` | close buffer, format+save, rename, code action, split/join, undotree |
| `-` / `,o` | oil: edit the current file's directory / the project root as a buffer (float) |
| `,ha` `,hl` `,1`…`,9` | harpoon: pin file, open the list, jump to slot |
| `,w` `,e` `<leader>j` `<leader>k` | window left / right / up / down |
| `A-h` / `A-l` | previous / next buffer |
| `C-j` / `C-k` | add multicursor above / below |
| `Tab` / `S-Tab` (visual) | indent / dedent keeping the selection |
| `d` `D` `x`-mode `p` `s` `<BS>` `<Del>` | never touch the clipboard |
| `"` `'` `` ` `` `(` `[` `{` `<` (visual) | wrap the selection |
| `jj` | leave insert mode |

## Behaviour worth knowing

- **Autosave**: a buffer is written the moment you leave insert mode (`jj`)
  and 300ms after a normal-mode edit, never mid-typing, and never formatted —
  `,f` formats.
- **Diagnostics**: only errors get virtual text. Go's `shadow` diagnostic is
  dropped; shadowed variables get a color instead.
- **Formatting**: goimports + `golangci-lint fmt` for Go, the project's
  prettier for JS/TS, `buf format` for proto; mason binaries lose to the
  project's PATH.
- **Protobuf**: `buf lsp serve` gives compile errors, buf lint (per the
  module's `buf.yaml`), navigation, rename and completion. Breaking-change
  checks aren't exposed over LSP — run `buf breaking`.
- **`gc` on a selection within a line** wraps it in a block comment,
  `foo(/* bar */, baz)`, as IntelliJ comments a selection (and unwraps
  one). Linewise `gc` and `gcc` stay line comments; in JSX markup the
  comment is `{/* … */}`; languages without block comments (Zig, Gleam)
  keep the line comment.
- **Sessions**: a bare `nvim` in a directory you've worked in restores that
  session (persistence.nvim) instead of showing the dashboard; the dashboard
  appears only when there's nothing to restore. Quitting with no file open
  forgets the directory's session, so the next bare `nvim` there starts
  with the dashboard again.
- **Root** is the directory nvim was launched from, not the LSP root.

## Tests

`tests/run.sh` drives headless nvim against small fixtures in each
language and prints PASS/FAIL per behaviour. Suites: `go` (gd/gh, usages
popup, autosave, popups), `comment` (block comments on a selection),
`rust` (gs filtering, italics), `session`, `copilot`, `proto`, `scroll`
and `keys` (j/k swaps). Needs gopls, rust-analyzer and buf.
