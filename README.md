# DrawioToImg

Render Draw.io diagrams and inline SVG in Neovim. Based on [MmdToImg](https://github.com/skapoor8/MmdToImg), with optional Snacks image previews.

## Prerequisites

- Neovim 0.10 or later.
- [Draw.io Desktop](https://github.com/jgraph/drawio-desktop) for `.drawio` and `.drawio.svg` files, with `drawio` on your PATH. On macOS the plugin also detects `/Applications/draw.io.app/Contents/MacOS/draw.io`.
- `rsvg-convert` from [librsvg](https://gnome.pages.gitlab.gnome.org/librsvg/) for plain SVG and inline SVG. Install with `brew install librsvg` on macOS or `sudo apt install librsvg2-bin` on Debian/Ubuntu.
- Optional previews: [snacks.nvim](https://github.com/folke/snacks.nvim), Markdown and Markdown-inline Treesitter parsers, and a supported terminal such as Kitty or Ghostty.

Draw.io Desktop may require a graphical session. For headless Linux, configure `command` to a wrapper that runs `xvfb-run -a drawio "$@"`.

## Installation

### lazy.nvim

The plugin lives in `libs/DrawioToImg`. Add that directory to Neovim’s runtime path before you call `setup()`. The runtime path is the list of directories that Neovim searches for plugins.

Add this plugin specification:

```lua
{
  "skapoor8/DrawioToImg",
  lazy = false,
  opts = {},
  config = function(plugin, opts)
    vim.opt.runtimepath:append(plugin.dir .. "/libs/DrawioToImg")
    require("drawiotoimg").setup(opts)
  end,
}
```

### vim-plug

Add the plugin to your vim-plug block and run `:PlugInstall`:

```vim
call plug#begin(stdpath('data') . '/plugged')
Plug 'skapoor8/DrawioToImg', { 'tag': '*' }
call plug#end()
```

After `plug#end()`, configure the plugin:

```lua
local root = vim.fn.stdpath("data") .. "/plugged/DrawioToImg"
vim.opt.runtimepath:append(root .. "/libs/DrawioToImg")
require("drawiotoimg").setup()
```

If you use a different vim-plug installation directory, change `root` to match it.

### Native Git packages

Clone the plugin into Neovim's package directory:

```sh
git clone --depth 1 https://github.com/skapoor8/DrawioToImg.git \
  ~/.local/share/nvim/site/pack/plugins/start/DrawioToImg
```

Add this to your Neovim configuration:

```lua
local root = vim.fn.stdpath("data") .. "/site/pack/plugins/start/DrawioToImg"
vim.opt.runtimepath:append(root .. "/libs/DrawioToImg")
require("drawiotoimg").setup()
```

If you use a custom package directory, change `root` to match it.

## Usage

Saving a `.drawio` or `.drawio.svg` file exports a PNG beside it. Plain `.svg` files inside a directory named `diagrams` also export automatically. Opening a Markdown link creates a missing PNG or refreshes a stale one. Draw.io files work outside `diagrams` too.

| Source | Generated PNG |
| --- | --- |
| `diagrams/architecture.drawio` | `diagrams/architecture.drawio.png` |
| `diagrams/architecture.drawio.svg` | `diagrams/architecture.drawio.png` |
| `diagrams/architecture.svg` | `diagrams/architecture.png` |

Use either Markdown image links or ordinary links:

```markdown
![Architecture](diagrams/architecture.drawio.svg)
[Architecture](diagrams/architecture.drawio)
![Flow](diagrams/flow.svg)
```

Keep only one editable source for each base name: `architecture.drawio` and `architecture.drawio.svg` intentionally share their PNG. Commit the generated PNG when readers outside Neovim need it, and link directly to that PNG for portable Markdown. A `.drawio` link itself does not become an image in GitHub's Markdown renderer.

Rendering runs in the background with bounded parallel workers (`max_concurrency`, default `3`). Saving an active diagram queues another render. Output PNGs are validated (IHDR signature and positive dimensions), staged beside the destination, backed up, and atomically renamed so failed commands always preserve the previous PNG. Draw.io exports the first page, preserving the source diagram's colors; no automatic light/dark recoloring is applied.

The plugin provides these commands:

- `:DrawioToImg [file]` renders the current file or a selected `.drawio`/`.svg` file.
- `:DrawioToImgAll [directory]` renders supported diagrams below a selected directory, the Git root, or the current directory. It skips `.git`, `node_modules`, `target`, `.cache`, and symbolic links.
- `:DrawioToImgError` opens a focusable, selectable floating window with the full error text for the inline diagram error at or nearest the cursor.

## Inline SVG and Draw.io blocks

Raw `<svg>...</svg>` elements render automatically outside code fences. Code fences remain visible as source by default, including `svg`, `drawio`, and `markdown` examples.

If you explicitly want top-level `svg` and `drawio` fences to become previews, set `inline_fences = true`. For example:

````markdown
```svg
<svg xmlns="http://www.w3.org/2000/svg" width="120" height="60">
  <rect width="120" height="60" fill="#2563eb"/>
</svg>
```

```drawio
<mxfile><diagram name="Page-1"><mxGraphModel><root>
  <mxCell id="0"/><mxCell id="1" parent="0"/>
  <mxCell id="2" value="Hello" vertex="1" parent="1">
    <mxGeometry x="0" y="0" width="120" height="60" as="geometry"/>
  </mxCell>
</root></mxGraphModel></diagram></mxfile>
```
````

Raw SVG supports both multiline and single-line elements. Start the opening `<svg>` tag on its own line, optionally indented up to three spaces. XML declarations outside the element are not part of the preview. Examples inside other code fences, lists, and block quotes remain source. Image links inside fenced Markdown examples also stay as code.

For raw SVG (and fenced diagrams when opted in), the PNG visually replaces the source in normal mode. Enter Insert mode inside a block to edit its source; return to normal mode to restore the preview. Only the edited block toggles while untouched sibling blocks stay mounted. Opening Markdown, scrolling, editing, external reloads (`FileChangedShellPost`, `FocusGained`, or `require("drawiotoimg").refresh()`), and colorscheme or `background` changes refresh previews without a command. Inline images live in Neovim's configuration-aware cache (`stdpath("cache") .. "/drawiotoimg/inline"`). No links or generated files are inserted into Markdown. Inline detection does not require Treesitter.

To stay responsive and avoid exhausting terminal or Snacks image storage on multi-diagram documents, inline previews window active placements to the visible viewport (plus a margin updated on `WinScrolled`), unmount off-screen blocks, prioritize visible diagrams at the front of the parallel render queue, clamp SVG zoom using tighter inline limits (`inline_max_png_rgba` and `inline_max_png_dimension`), and bypass `Snacks.image.doc._img` for owned blocks and fenced examples so Snacks does not write duplicate cache files to disk. Failed inline renders stay silent (no notification toasts), display formatted `DrawioToImgError` virtual lines without concealing the source, and publish the full error as a Neovim diagnostic (selectable via `vim.diagnostic.open_float()`, `<leader>cd`, or `:DrawioToImgError`). Failed linked renders back off until the source file changes on disk so focus or scroll refreshes do not spam error toasts.

An optional `inline_source_visible(buf, first, last)` callback controls visibility for each block. The block line numbers are one-based and inclusive. Return `true` to show source, `false` to show the preview, or `nil` to use the default editing policy.

Unchanged refreshes preserve image placements and virtual rows. On Neovim 0.11.4 and later, buffers showing inline diagrams install a local scroll guard for `Ctrl-Y` and upward mouse scrolling to work around Neovim's [conceal/virtual-line upward scrolling bug](https://github.com/neovim/neovim/issues/42317). Existing user mappings stay intact, Snacks scroll animations pause only while inline previews are mounted, and previous settings return when previews close.

Plain SVG uses librsvg: browser-only SVG features such as HTML `foreignObject` labels may render differently. Keep editable Draw.io SVGs named `.drawio.svg` so they use the Draw.io exporter, which retains those labels. Inline SVG should be self-contained; relative external resources are not copied into its cache directory.

## Snacks image previews

DrawioToImg detects Snacks and configures image previews automatically. No resolver configuration is needed. Set `snacks = false` to disable automatic integration.

Snacks displays the generated PNG in place of the link via bounded, idempotent versioned cache symlinks. The source document stays intact. Existing Snacks resolvers, including MmdToImg, remain available for other images. SVG files with a sibling `.mmd` source stay with MmdToImg for themed previews. Ordinary link detection uses the Markdown-inline Treesitter parser; image links use Snacks' normal detection. Spaces in destinations can use Markdown angle brackets or URL encoding.

## Configuration

```lua
require("drawiotoimg").setup({
  command = "drawio",
  svg_command = "rsvg-convert",
  auto_render = true,
  snacks = true,
  inline_svg = true, -- preview raw SVG outside code fences
  inline_fences = false, -- opt in to rendering svg/drawio fences
  scale = 2,
  max_png_rgba = 12 * 1024 * 1024,
  max_png_dimension = 2400,
  inline_max_png_rgba = 4 * 1024 * 1024,
  inline_max_png_dimension = 1600,
  max_concurrency = 3,
  timeout = 120000, -- milliseconds per export
  -- inline_source_visible = function(buf, first, last)
  --   return nil -- true: source; false: preview; nil: default editing policy
  -- end,
})
```

Use an executable path for a custom command, including paths with spaces. Arguments are passed separately, without a shell. `scale` sets the PNG zoom/scale multiplier. `max_png_rgba` and `max_png_dimension` clamp SVG exports for standalone renders, while `inline_max_png_rgba` and `inline_max_png_dimension` apply tighter terminal-safe limits to inline previews. `max_concurrency` sets the maximum number of parallel render workers. Set `snacks = false` for export-only use, or `inline_svg = false` to retain link previews and example-fence filtering without inline replacements. The source visibility callback uses one-based inclusive line numbers, matching MmdToImg.

## Development

The plugin lives in `libs/DrawioToImg` with strict one-way Lua module layers:

- `lua/drawiotoimg/config.lua`: configuration defaults, validation, and directory exclusions.
- `lua/drawiotoimg/utils/`: pure stateless helpers (`diagram.lua`, `fence.lua`, `outputs.lua`, `png.lua`, `resolver.lua`).
- `lua/drawiotoimg/services/`: `Service.define` stateful workers (`service.lua`, `render_service.lua`, `snacks_service.lua`), with zero `ui/` imports and zero `vim.notify` calls.
- `lua/drawiotoimg/ui/`: `Component.define` per-buffer UI lifecycle components (`component.lua`, `inline_preview.lua`, `inline_view.lua`, `scroll_guard.lua`), with zero `services/` imports.
- `lua/drawiotoimg/init.lua`: thin public API facade, user commands, autocmds, `vim.notify`, and dependency wiring.

Embedded-Neovim TypeScript E2E journeys live in `e2e/`. The root `doc` symlink exposes `libs/DrawioToImg/docs` to Neovim's help system. Run `:helptags ALL` once after a manual installation, then open `:help drawiotoimg.txt`. Use Mise 2026.10.15 or later to install the locked tool dependencies. Install the tools and run the checks:

```sh
mise trust
mise -C libs/DrawioToImg install --locked
mise run //libs/DrawioToImg:install
mise run //libs/DrawioToImg:build
mise run //libs/DrawioToImg:lint
mise run //libs/DrawioToImg:unit
mise run //libs/DrawioToImg:test
mise run e2e:install
mise run e2e:typecheck
mise run e2e:test
```

To test a local checkout in your own Neovim configuration without editing your plugin spec manually, run `mise run install:local` (and `mise run install:latest` to switch back to the remote release).

The Lua BDD and TypeScript E2E test suites enforce static import boundaries and cover real librsvg conversion, stub Draw.io CLI argument boundaries, paths with spaces, SVG scale clamping, atomic PNG rollback, scan exclusions, link resolution, bounded cache symlinks, viewport-windowed inline previews, per-block Insert diffing, parallel priority scheduling, external reloads, `Snacks.image.doc._img` bypass, inline error recovery, and upward scroll guards. Set `RSVG_CONVERT=/path/to/rsvg-convert` to select a local test binary. Premise runs the library checks using the tool versions declared in `libs/DrawioToImg/mise.toml`. Draw.io Desktop remains an external prerequisite for rendering editable diagrams. The plugin installs from Git and requires no uploaded release artifacts.

## License

[MIT](LICENSE). Adapted from MmdToImg by Siddharth Kapoor.
