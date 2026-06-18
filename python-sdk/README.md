# CodeDraft Python Plugin SDK

Write out-of-process plugins for CodeDraft in Python — no dependencies, pure standard library.

---

## Quick start

```python
from codedraft_plugin import Plugin

plugin = Plugin(name="Hello World")

@plugin.command("hello.greet")
async def greet(ctx, args):
    name = args.get("name", "World")
    await ctx.ui.info(f"Hello, {name}!")

plugin.run()  # blocks; reads stdin / writes stdout
```

Put this in `main.py` next to a `codedraft.plugin.json` manifest and point CodeDraft at the directory.

---

## The golden rule: never print to stdout

**stdout is the protocol channel.** Any stray byte written there corrupts the framing and breaks the connection.

- Use `log()` (writes to stderr) for all diagnostics.
- Never use `print()` — the SDK installs a guard that raises `RuntimeError` on any direct `sys.stdout` write.

```python
from codedraft_plugin import log

log("plugin started")           # [INFO]  to stderr
log("verbose detail", "DEBUG")  # [DEBUG] to stderr
```

---

## Wire protocol

```
Transport:    subprocess stdin (host→plugin) / stdout (plugin→host)
Framing:      LSP-style Content-Length headers
              Content-Length: <N>\r\n\r\n<N bytes of UTF-8 JSON>
Encoding:     JSON-RPC 2.0
Positions:    {line, character}  0-based, UTF-16 code units
```

### Handshake sequence

```
host  →  plugin : request  initialize  {protocolVersion, hostVersion, capabilities}
plugin→  host   : result               {protocolVersion, contributes}
host  →  plugin : notify   initialized {}
```

After that, either side may send messages.

### Host → plugin requests

| Method | Params | Reply |
|--------|--------|-------|
| `command/execute` | `{commandId, args}` | `{}` or any JSON |
| `runner/run` | `{documentUri, syntaxName}` | `{}` or any JSON |

### Host → plugin notifications

| Method | Params |
|--------|--------|
| `event/didChangeTextDocument` | `{documentUri, version, changes}` |
| `event/didChangeSelection` | `{documentUri, selections}` |
| `event/didSaveTextDocument` | `{documentUri}` |
| `shutdown` | `{}` |

### Plugin → host requests

| Method | Params | Result |
|--------|--------|--------|
| `buffer/getText` | `{uri}` | `{text, version}` |
| `buffer/applyEdit` | `{uri, version, edits:[{range,newText}]}` | `{applied}` |
| `editor/getSelection` | `{uri}` | `{selections}` |
| `ui/showMessage` | `{level, text}` | `{}` |
| `host/getDocumentList` | `{}` | `[{uri, displayName, syntaxName}]` |

`buffer/applyEdit` returns `{applied: false}` when the version is stale — re-fetch with `buffer/getText` before retrying.

---

## Manifest (`codedraft.plugin.json`)

```json
{
  "id": "com.example.myplugin",
  "name": "My Plugin",
  "version": "1.0.0",
  "description": "What it does.",
  "main": "main.py",
  "runtime": "python3",
  "contributes": {
    "commands": [
      { "id": "myplugin.action", "title": "My Plugin: Action" }
    ]
  },
  "requiresCapabilities": ["readBuffer"]
}
```

---

## API reference

### `Plugin(name, version, description, requires_capabilities)`

```python
plugin = Plugin(
    name="Word Count",
    version="1.0.0",
    requires_capabilities=["readBuffer"],
)
```

#### `@plugin.command(command_id)`

```python
@plugin.command("wordcount.count")
async def count(ctx: CommandContext, args: dict) -> None:
    result = await ctx.buffer.get_text()
    await ctx.ui.info(f"{len(result.text.split())} words")
```

#### `@plugin.runner(syntax_name)`

Called when the host's play button fires for a file whose syntax matches.

```python
@plugin.runner("Python")
async def run_python(ctx: CommandContext) -> None:
    result = await ctx.buffer.get_text()
    # ... run the code ...
```

Use `"*"` as a wildcard syntax name.

#### `@plugin.on_event(event)`

```python
@plugin.on_event("didSaveTextDocument")
async def on_save(params: dict) -> None:
    log(f"saved: {params['documentUri']}")
```

#### `plugin.run()`

Installs the stdout guard, performs the handshake, and blocks until shutdown.

---

### `CommandContext` (`ctx`)

Passed to every command / runner handler.

| Attribute | Type | Description |
|-----------|------|-------------|
| `ctx.document_uri` | `str` | URI of the active document |
| `ctx.syntax_name` | `str` | Syntax name (runners only) |
| `ctx.buffer` | `_BufferNS` | Buffer read/write helpers |
| `ctx.editor` | `_EditorNS` | Selection helpers |
| `ctx.ui` | `_UINS` | Show messages |
| `ctx.host` | `_HostNS` | Document list |

#### `ctx.buffer`

```python
result = await ctx.buffer.get_text()           # GetTextResult(text, version)
result = await ctx.buffer.get_text(uri="...")  # explicit URI

applied = await ctx.buffer.apply_edit(
    version=result.version,
    edits=[TextEdit(Range(Position(0,0), Position(0,5)), "Hello")]
)
if not applied.applied:
    # stale version — re-fetch and retry
    ...
```

#### `ctx.ui`

```python
await ctx.ui.info("All done!")
await ctx.ui.warn("Something looks off")
await ctx.ui.error("Fatal error")
await ctx.ui.show_message("info", "Generic form")
```

#### `ctx.host`

```python
docs = await ctx.host.get_document_list()
for doc in docs:
    print(doc.uri, doc.display_name, doc.syntax_name)
```

---

### Data types

```python
from codedraft_plugin import Position, Range, TextEdit, GetTextResult, ApplyEditResult, DocumentInfo

Position(line=0, character=0)
Range(start=Position(0,0), end=Position(0,5))
TextEdit(range=Range(...), new_text="replacement")
```

---

## Running the tests

```bash
cd python-sdk/tests
python3 run_tests.py        # plain stdlib, no dependencies
python3 -m pytest run_tests.py  # if pytest is installed
```

Tests cover:
- Frame reader: partial reads, concatenated frames, separator bytes in body, unicode/emoji
- Stdout guard
- Full handshake via subprocess
- `echo` and `wordcount` plugin integration
- Stale version on `buffer/applyEdit`
- Graceful shutdown via `shutdown` notification
- Graceful shutdown on stdin EOF
- Large (50KB unicode) frames
