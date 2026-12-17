# Lux9 Native Swift Port & Multi-Platform IDE Plan

## Vision & Architecture
Rewrite the Lux9 bytecode compiler, VM, and standard library in pure, zero-dependency Swift. Building the runtime as a standalone **Swift Package** allows the exact same engine to power native apps on **iPadOS**, **macOS**, and **visionOS**, while keeping the UI minimal and avoiding heavy external libraries.

### Repository Structure
Keep the C/Plan 9/POSIX roots untouched and isolate the Apple ecosystem port in a dedicated directory on your branch:

```text
lux/
├── plan9/              # Existing Plan 9 source
├── posix/              # Existing POSIX C source (reference implementation)
└── apple/              # New pure-Swift workspace
    ├── LuxCore/        # Swift Package (Bytecode Compiler, VM, StdLib)
    └── LuxIDE/         # Multi-platform SwiftUI App (iPadOS, macOS, visionOS)
```

---

## Phase 1: `LuxCore` — Pure Swift VM & Compiler
*Goal: Port `posix/*` logic into clean, idiomatic Swift using only Apple's built-in frameworks (`Foundation`, `CryptoKit`, `Network`).*

### 1.1 Lexer & AST / Bytecode Compiler
- [x] **Scanner (`Scanner.swift`)**: Port tokenizing logic from C. Use Swift `String.Index` or `UTF8View` for fast character scanning.
- [x] **Chunk & OpCodes (`Bytecode.swift`)**: Define opcodes using a Swift `enum OpCode: UInt8` (e.g., `.constant`, `.add`, `.jump`, `.call`, `.closure`).
- [x] **Compiler (`Compiler.swift`)**: Pratt parser / single-pass bytecode emitter with collected errors (line numbers for IDE highlights). fun/call/closures/class/import/array done.

### 1.2 Virtual Machine & Memory
- [x] **Value Representation (`Value.swift`)**: Use a tagged `enum Value` instead of C unions/NaN-boxing for safety and readability:
  - `.number(Double)`
  - `.bool(Bool)`
  - `.string(String)`
  - `.array([Value])`
  - `.dict([String: Value])`
  - `.function(LuxClosure)` *(deferred — with VM object model)*
  - `.instance(LuxInstance)` *(deferred — with VM object model)*
  - `.nil`
- [x] **Memory Management**: Rely on Swift **ARC** instead of porting the mark-and-sweep GC. *(Note: Use `weak` or `unowned` references only if circular references become an issue in long-running servers).*
- [x] **VM Execution Loop (`VM.swift`)**: Bytecode dispatch loop with call/closure/upvalues, class/instance, arrays, import, and natives.
- [x] **Output Routing**: Instead of calling C `printf`, route `print` and runtime errors to an injectable closure `var onOutput: (String) -> Void` so the SwiftUI console captures output live.

### 1.3 Stripped-Down Standard Library
Keep only what makes sense in a sandboxed Apple app environment:
- [x] **Core Runtime**: `typeof()`, `clock()`, `epoch()`, `sleep()`, `args()`, `getenv()`, math (`floor` / `abs` / `ceil` / `sqrt` / `pow` / `log` / `sin` / `cos`), `len()` (no process-killing `exit()`).
- [x] **String helpers**: `strFind` / `strStartsWithAt` / `strSlice` / `strTrim` / `strSplit` (Character indices, matching Apple `len` / `str[i]`).
- [x] **Forms**: `urlDecode` / `parseForm` (objects → instances) / `getField` (instances and dicts).
- [x] **Array helpers**: `arrayIndexOf` / `arrayContains` / `arraySort` / `arrayBinarySearch` (all-number or all-string sort; in-place).
- [x] **File I/O**: `readFile` / `writeFile` / `appendFile` / `deleteFile` / `fileExists` / `createDir` / `listDir` scoped to Documents via `FileManager`. **`File(path)`** with `.ok` / `.readLine()` / `.close()`.
- [x] **JSON / XML / CSV**: `parseJSON` / `toJSON` via `JSONSerialization` (objects → instances, arrays → arrays, failure → nil); `parseXml(xml, tag)` tag extractor; `parseCSV(text, [sep])`.
- [x] **Templates & Markdown**: `renderTemplate` (`{{ }}`, `{% for %}`) and `markdownToHtml` / `renderMarkdown` in `TextNatives.swift`.
- [x] **Crypto**: `sha256` / `hmacSha256` via Apple's `CryptoKit` (`SHA256`, `HMAC<SHA256>`).
- [x] **HTTP Client**: `httpGet` / `httpPost` / `httpPut` / `httpRequest` / `httpStat` / `httpStream` via `URLSession` (sync bridge). `httpStat.reused` is always false on Apple (no CURL handle cache).
- [x] **SQLite**: `dbConnect("sqlite", path)` / `dbQuery` / `dbClose` via system `libsqlite3`, Documents-sandboxed.
- [x] **HTTP Server**: `httpServe` / `httpStop`; **`Server(port)`** with `.get` / `.post` / `.use(middleware)` / `.static` / `.start` / `.handle` / `.stop`. Middleware signature `fun(req, res, next)`.
- [x] **Vhost (Apple)**: `server.vhost(host, root)`, Host header on `req.host`, `getHost` / `postHost`. `server.workers(n)` is a no-op (no fork on iOS/iPadOS); samples that call it still run.
- [x] **Omitted from iOS/iPadOS**: `fork()`, raw shell `run()`, and non-SQLite DB drivers (postgres/mysql/oracle).
- [x] **Project root**: `SandboxFS.rootURL` — Documents by default; macOS IDE can point at a posix lux checkout.

---

## Phase 2: `LuxIDE` — Lightweight Multi-Platform UI
*Goal: A clean, raw, distraction-free code editor with zero third-party UI libraries, keeping graphics simple.*

### 2.1 Core Layout (SwiftUI)
- [x] **Project Setup**: Create a Multiplatform App target in Xcode (`iPadOS`, `macOS`, `visionOS`) linking `LuxCore`. *(XcodeGen project at `apple/LuxIDE/` with schemes `LuxIDE_iOS` / `_macOS` / `_visionOS`.)*
- [x] **Split View**: `NavigationSplitView` with Documents sidebar + editor/console.
  - **Left Sidebar**: `.lux` files in the app `Documents` folder (`+` / delete / open).
  - **Center Pane**: Code editor (auto-saves on Run).
  - **Bottom / Right Pane**: Monospaced output console with `Run` (Cmd+R) and `Clear` buttons.

### 2.2 Raw Lightweight Code Editor
- [x] **Starter Editor**: Replaced by `CodeEditor` (`UITextView` / `NSTextView`) with monospaced font and autocorrect/smart-quotes off.
- [x] **Syntax Highlighting**: `LuxHighlighter` colors keywords, strings, numbers, and `//` comments; compile-error lines get a red wash. Missing-`;` errors also print a console tip (`← missing semicolon?`).
- [x] **Line numbers / Find / Export**: Gutter line numbers locked to editor scroll; ⌘F find bar; Export (macOS save panel) / Share (iOS). Highlighting no longer jumps a long file to the bottom when typing quotes/braces. Documents listings resolve `/var` vs `/private/var` so paths stay `hello.lux`, not `ocuments/hello.lux`.
- [x] **macOS Open Project Folder**: Sidebar **Open Folder…** (⇧⌘O) points Lux at your posix repo — edit/run the same `examples/*.lux` / `tests/*.lux` files. **Documents** resets to the sandboxed folder.
- [x] **Multi-language edit**: Sidebar also lists `.py` / `.js` / `.ts` / `.md` / etc. Light highlighting for Python & JS; console / Run / Format / Lint only for `.lux`.
- [x] **iPad / visionOS Files picker**: Sidebar **Open Folder…** via `fileImporter` (Folders / iCloud Drive) with security-scoped bookmark restore; **Documents** resets sandbox root.
- [x] **Live console while server runs**: After Run, HTTP `print` (e.g. middleware logger) keeps streaming into Console; **LIVE** badge while `Server` / `httpServe` is up. Prefer this over a separate debug screen to avoid clutter.

---

## Phase 3: Cross-Platform Polish & Parity
- [x] **Test Suite**: LuxCore tests including parity runners for `tests/basicoop.lux`, `closure.lux`, `c28_methods.lux`, `test_json.lux`, `test_array_algorithms.lux`, `test_file_readline.lux`, `test_form_decode.lux`.
- [x] **macOS / iOS / visionOS builds**: All three schemes build.
- [x] **Developer Tools**: `LuxFormatter` / `LuxLint` in LuxCore; IDE **Format** (⇧⌘I) and **Lint** (⇧⌘L) toolbar buttons; also `formatLux()` native.

---

## Phase 4: Chat surface (OpenAI-compatible)
*Separate sheet — not stuffed into Console.*

- [x] **Chat sheet**: Toolbar bubble (⇧⌘K) / Lux → Chat… opens a sheet on all platforms.
- [x] **Settings**: `baseURL` (default `https://api.openai.com/v1`), API key (Keychain), model name.
- [x] **Transport**: `POST {baseURL}/chat/completions` via `URLSession` with SSE streaming; non-stream fallback.
- [x] **Context**: Optional “Attach current buffer” so the model can see the open `.lux` file.
- [x] **No console merge**: Chat stays its own transcript; Console remains Run / LIVE server logs only.
- [x] **Model list**: Settings → Refresh models (`GET /models`); blank API key OK for LAN Ollama.

---

## Phase 5: Chat polish & providers (roadmap)
*Prioritized from real Ollama / work Bedrock use.*

### Chat UX
- [x] **Delete individual turns** (swipe / context menu / ✕) **and keep Clear** for wipe-all. Both stay.
- [ ] **Resubmit / edit & resend** last user message — useful after model swaps; easy to get wrong (truncate history vs branch). Park until delete-turns feels good.
- [x] **Context setting** — history budget (trim older turns), optional `max_tokens` + Ollama `num_ctx`. Defaults ~24k chars iPad / ~48k macOS.
- [x] **Usage (compact)** — collapsed disclosure under composer: chars sent + provider tokens when returned (`stream_options.include_usage`).
- [ ] **Selection-only attach** (not whole buffer) + clearer “attached” chip when toggle is on.
- [ ] **macOS side panel** optional; sheet stays default on iPad.

### Providers
- [ ] **OpenAI-compatible presets** — e.g. Ollama `http://host:11434/v1`, OpenAI, custom.
- [ ] **Bedrock via Lambda Converse** — already fits today: point `baseURL` at the Lambda OpenAI-shaped (or add a thin Converse adapter). No key if Lambda is open to your VPC/LAN.
- [ ] **Direct Bedrock (STS in Keychain)** — **access key + secret + session token** + region + model id; `Converse` / `ConverseStream`. Aimed at **QA temp creds that expire** (refresh/paste new STS). Not long-lived prod IAM on shared devices.
- [ ] Lambda remains the “no keys on device” path for work; STS path is for QA/personal when you already have short-lived creds.

### MCP (later)
- [ ] **MCP client option** — connect LuxIDE Chat to MCP servers (tools/resources) so the model can call Lux/file/http helpers under user approval.
- [ ] Start read-only (list resources / fetch docs); tool calls gated (approve each or allowlist).
- [ ] Likely macOS-first (process/stdio MCP); iPad via remote MCP HTTP/SSE bridge.
- [ ] **vs Cursor**: LuxIDE MCP would be in-app for tablet/Mac Lux editing. Cursor already has its own MCP + models; they don’t share sessions. Same Ollama `/v1` URL can be used from both independently.

---

### Last (after providers / MCP / chat polish)
*Intentionally parked — workarounds exist.*

- [ ] **SSH / SFTP in LuxIDE** — browse + open/save over SSH (Keychain keys); macOS-first. iPad harder (no long-lived background SSH).
  - **Until then:** **sshfs** (or similar) → **Open Folder…** on the mount.
- [ ] **Git in LuxIDE** — macOS MVP first: branch + dirty status, stage/commit via system `git`. Push/pull/auth and iPad (**libgit2**) later.
  - **Until then:** commit from Terminal / Cursor on the same folder (including sshfs mounts).

---

## Next Immediate Steps
1. Bedrock path (Lambda URL first; STS access/secret/token optional).
2. MCP after providers feel stable — powerful, but bigger surface area.
3. Optional: selection-only attach; resubmit last message.
4. Optional: run Python/JS via external shell on macOS only (out of scope for now — edit only).
5. **Last:** built-in SFTP + Git UI (sshfs + external git cover the gap).

