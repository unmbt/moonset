///|
#derive(Eq)
priv enum EditorMode {
  Gui
  Blocking
}

///|
priv struct EditorCommand {
  program : String
  args : Array[String]
  mode : EditorMode
}

///|
priv enum EditorOutcome {
  EditorResult(String)
  EditorEmpty
  EditorCancelled
  EditorError
}

///|
/// Tokenize a command string respecting single and double quotes without
/// invoking a shell (`SEC-001`).
fn split_command_tokens(raw : String) -> Array[String] {
  let parts : Array[String] = []
  let current = StringBuilder()
  let mut in_single = false
  let mut in_double = false
  for ch in raw.trim().to_array() {
    if ch == '\'' && !in_double {
      in_single = !in_single
    } else if ch == '"' && !in_single {
      in_double = !in_double
    } else if (ch == ' ' || ch == '\t') && !in_single && !in_double {
      let token = current.to_string()
      if token != "" {
        parts.push(token)
        current.reset()
      }
    } else {
      current.write_char(ch)
    }
  }
  let tail = current.to_string()
  if tail != "" {
    parts.push(tail)
  }
  parts
}

///|
fn editor_basename_lower(program : String) -> String {
  let slash = program.replace_all(old="\\", new="/")
  let base = match slash.rev_find("/") {
    Some(idx) => slash[idx + 1:].to_owned()
    None => slash
  }
  base.to_lower()
}

///|
fn editor_stem_lower(program : String) -> String {
  let base = editor_basename_lower(program)
  for ext in [".exe", ".cmd", ".bat", ".sh"] {
    if base.has_suffix(ext) {
      return base[:base.length() - ext.length()].to_owned()
    }
  }
  base
}

///|
fn is_known_gui_editor_stem(stem : String) -> Bool {
  match stem {
    "code"
    | "code-insiders"
    | "code - insiders"
    | "codium"
    | "vscodium"
    | "cursor"
    | "windsurf"
    | "antigravity"
    | "trae"
    | "kiro"
    | "positron"
    | "zed"
    | "zed-editor"
    | "zed-preview"
    | "subl"
    | "sublime_text"
    | "sublime"
    | "atom"
    | "webstorm"
    | "webstorm64"
    | "idea"
    | "idea64"
    | "clion"
    | "clion64"
    | "goland"
    | "goland64"
    | "rustrover"
    | "rustrover64"
    | "pycharm"
    | "pycharm64"
    | "phpstorm"
    | "phpstorm64"
    | "rubymine"
    | "rubymine64"
    | "rider"
    | "rider64"
    | "fleet"
    | "notepad"
    | "notepad++"
    | "kate"
    | "gedit"
    | "gnome-text-editor"
    | "xed"
    | "mousepad"
    | "mate"
    | "bbedit"
    | "nova"
    | "open" => true
    _ => false
  }
}

///|
fn has_blocking_wait_flag(args : Array[String]) -> Bool {
  for arg in args {
    match arg {
      "--wait" | "-w" | "-W" | "--nofork" | "-f" | "--block" => return true
      _ => ()
    }
  }
  false
}

///|
fn classify_editor_mode(program : String, args : Array[String]) -> EditorMode {
  if has_blocking_wait_flag(args) {
    return Blocking
  }
  if is_known_gui_editor_stem(editor_stem_lower(program)) {
    Gui
  } else {
    Blocking
  }
}

///|
fn parse_editor_spec(raw : String) -> EditorCommand? {
  let parts = split_command_tokens(raw)
  if parts.is_empty() {
    None
  } else {
    let program = parts[0]
    let args = parts[1:].to_owned()
    Some({ program, args, mode: classify_editor_mode(program, args), })
  }
}

///|
/// Resolve explicitly configured editor environment variables in priority order:
/// `MOONSET_EDITOR` -> `LAUNCH_EDITOR` -> `VISUAL` -> `EDITOR`.
fn parse_editor_env(env_lookup : (String) -> String?) -> EditorCommand? {
  for key in ["MOONSET_EDITOR", "LAUNCH_EDITOR", "VISUAL", "EDITOR"] {
    match env_lookup(key) {
      Some(v) if v.trim() != "" =>
        if parse_editor_spec(v) is Some(cmd) {
          return Some(cmd)
        }
      _ => ()
    }
  }
  None
}

///|
fn push_unique_str(out : Array[String], value : String) -> Unit {
  if value != "" && !out.contains(value) {
    out.push(value)
  }
}

///|
/// Infer preferred editor families from integrated terminal environment hints
/// (e.g. VS Code, Cursor, Windsurf, Antigravity, Zed, JetBrains).
fn detect_terminal_host_hints(
  env_lookup : (String) -> String?,
) -> Array[String] {
  let hints : Array[String] = []
  for
    key in [
      "VSCODE_GIT_ASKPASS_NODE", "VSCODE_GIT_ASKPASS_MAIN", "VSCODE_IPC_HOOK_CLI",
    ] {
    if env_lookup(key) is Some(raw) && raw.trim() != "" {
      let lower = raw.replace_all(old="\\", new="/").to_lower()
      if lower.contains("antigravity") {
        push_unique_str(hints, "antigravity")
      } else if lower.contains("cursor") {
        push_unique_str(hints, "cursor")
      } else if lower.contains("windsurf") {
        push_unique_str(hints, "windsurf")
      } else if lower.contains("trae") {
        push_unique_str(hints, "trae")
      } else if lower.contains("kiro") {
        push_unique_str(hints, "kiro")
      } else if lower.contains("vscodium") || lower.contains("codium") {
        push_unique_str(hints, "codium")
      } else if lower.contains("code - insiders") ||
        lower.contains("code-insiders") {
        push_unique_str(hints, "code-insiders")
      } else if lower.contains("vs code") ||
        lower.contains("/code.") ||
        lower.contains("/code/") ||
        lower.has_suffix("/code.exe") {
        push_unique_str(hints, "code")
      }
    }
  }
  if env_lookup("TERM_PROGRAM") is Some(tp) {
    let lower = tp.trim().to_lower()
    if lower == "zed" {
      push_unique_str(hints, "zed")
    } else if lower == "cursor" {
      push_unique_str(hints, "cursor")
    } else if lower == "windsurf" {
      push_unique_str(hints, "windsurf")
    } else if lower == "antigravity" {
      push_unique_str(hints, "antigravity")
    } else if lower == "vscode" {
      push_unique_str(hints, "code")
    }
  }
  if env_lookup("TERMINAL_EMULATOR") is Some(te) &&
    te.to_lower().contains("jetbrains") {
    for
      jb in [
        "webstorm", "idea", "rustrover", "goland", "clion", "pycharm", "phpstorm",
        "rubymine", "rider", "fleet",
      ] {
      push_unique_str(hints, jb)
    }
  }
  hints
}

///|
fn canonical_windows_editor_family(exe_path : String) -> String? {
  let lower_path = exe_path.replace_all(old="\\", new="/").to_lower()
  if lower_path.contains("crashpad") ||
    lower_path.contains("updater") ||
    lower_path.contains("/unins") {
    return None
  }
  match editor_basename_lower(exe_path) {
    "code.exe" => Some("code")
    "code - insiders.exe" => Some("code-insiders")
    "vscodium.exe" | "codium.exe" => Some("codium")
    "cursor.exe" => Some("cursor")
    "windsurf.exe" => Some("windsurf")
    "antigravity.exe" => Some("antigravity")
    "trae.exe" => Some("trae")
    "kiro.exe" => Some("kiro")
    "zed.exe" => Some("zed")
    "sublime_text.exe" => Some("subl")
    "webstorm64.exe" | "webstorm.exe" => Some("webstorm")
    "idea64.exe" | "idea.exe" => Some("idea")
    "clion64.exe" | "clion.exe" => Some("clion")
    "goland64.exe" | "goland.exe" => Some("goland")
    "rustrover64.exe" | "rustrover.exe" => Some("rustrover")
    "pycharm64.exe" | "pycharm.exe" => Some("pycharm")
    "phpstorm64.exe" | "phpstorm.exe" => Some("phpstorm")
    "rubymine64.exe" | "rubymine.exe" => Some("rubymine")
    "rider64.exe" | "rider.exe" => Some("rider")
    "fleet.exe" => Some("fleet")
    "notepad++.exe" => Some("notepad++")
    _ => None
  }
}

///|
fn pick_best_candidate(
  found : Array[(String, EditorCommand)],
  preferred_hints : Array[String],
) -> EditorCommand? {
  if found.is_empty() {
    return None
  }
  for hint in preferred_hints {
    for entry in found {
      if entry.0 == hint {
        return Some(entry.1)
      }
    }
  }
  let priority : Array[String] = [
    "code", "code-insiders", "cursor", "windsurf", "antigravity", "trae", "kiro",
    "codium", "zed", "subl", "webstorm", "idea", "rustrover", "goland", "clion",
    "pycharm", "phpstorm", "rubymine", "rider", "fleet", "notepad++", "kate", "gedit",
    "gnome-text-editor",
  ]
  for family in priority {
    for entry in found {
      if entry.0 == family {
        return Some(entry.1)
      }
    }
  }
  Some(found[0].1)
}

///|
/// Match a running Windows GUI editor executable path against supported editors.
fn match_windows_running_editor(
  process_paths : Array[String],
  preferred_hints : Array[String],
) -> EditorCommand? {
  let found : Array[(String, EditorCommand)] = []
  let seen_families : Array[String] = []
  for raw in process_paths {
    let path = raw.trim().to_owned()
    if path == "" {
      continue
    }
    if canonical_windows_editor_family(path) is Some(family) &&
      !seen_families.contains(family) {
      seen_families.push(family)
      found.push((family, { program: path, args: [], mode: Gui, }))
    }
  }
  pick_best_candidate(found, preferred_hints)
}

///|
fn extract_macos_app_bundle(path : String) -> (String, String)? {
  match path.find(".app/") {
    Some(idx) => {
      let bundle = path[:idx + 4].to_owned()
      let name = match bundle.rev_find("/") {
        Some(slash) => bundle[slash + 1:].to_owned()
        None => bundle
      }
      Some((bundle, name))
    }
    None => None
  }
}

///|
fn match_macos_running_editor(
  process_lines : Array[String],
  preferred_hints : Array[String],
) -> EditorCommand? {
  let found : Array[(String, EditorCommand)] = []
  let seen_families : Array[String] = []
  for raw in process_lines {
    let line = raw.trim().to_owned()
    if line == "" || line.contains("Helper") {
      continue
    }
    guard extract_macos_app_bundle(line) is Some((bundle, app_name)) else {
      continue
    }
    let lower_app = app_name.to_lower()
    let mapped : (String, EditorCommand)? = if lower_app ==
      "visual studio code.app" {
      Some(
        (
          "code",
          {
            program: bundle + "/Contents/Resources/app/bin/code",
            args: [],
            mode: Gui,
          },
        ),
      )
    } else if lower_app == "visual studio code - insiders.app" {
      Some(
        (
          "code-insiders",
          {
            program: bundle + "/Contents/Resources/app/bin/code-insiders",
            args: [],
            mode: Gui,
          },
        ),
      )
    } else if lower_app == "cursor.app" {
      Some(
        (
          "cursor",
          {
            program: bundle + "/Contents/Resources/app/bin/cursor",
            args: [],
            mode: Gui,
          },
        ),
      )
    } else if lower_app == "windsurf.app" {
      Some(
        (
          "windsurf",
          {
            program: bundle + "/Contents/Resources/app/bin/windsurf",
            args: [],
            mode: Gui,
          },
        ),
      )
    } else if lower_app == "antigravity.app" {
      Some(
        (
          "antigravity",
          {
            program: bundle + "/Contents/Resources/app/bin/antigravity",
            args: [],
            mode: Gui,
          },
        ),
      )
    } else if lower_app == "trae.app" {
      Some(
        (
          "trae",
          {
            program: bundle + "/Contents/Resources/app/bin/trae",
            args: [],
            mode: Gui,
          },
        ),
      )
    } else if lower_app == "vscodium.app" {
      Some(
        (
          "codium",
          {
            program: bundle + "/Contents/Resources/app/bin/codium",
            args: [],
            mode: Gui,
          },
        ),
      )
    } else if lower_app == "zed.app" || lower_app == "zed preview.app" {
      Some(
        (
          "zed",
          { program: bundle + "/Contents/MacOS/cli", args: [], mode: Gui, },
        ),
      )
    } else if lower_app == "sublime text.app" {
      Some(
        (
          "subl",
          {
            program: bundle + "/Contents/SharedSupport/bin/subl",
            args: [],
            mode: Gui,
          },
        ),
      )
    } else if lower_app.has_prefix("webstorm") {
      Some(
        (
          "webstorm",
          { program: "/usr/bin/open", args: ["-a", bundle], mode: Gui, },
        ),
      )
    } else if lower_app.has_prefix("intellij idea") {
      Some(
        ("idea", { program: "/usr/bin/open", args: ["-a", bundle], mode: Gui, }),
      )
    } else if lower_app.has_prefix("rustrover") {
      Some(
        (
          "rustrover",
          { program: "/usr/bin/open", args: ["-a", bundle], mode: Gui, },
        ),
      )
    } else if lower_app.has_prefix("goland") {
      Some(
        (
          "goland",
          { program: "/usr/bin/open", args: ["-a", bundle], mode: Gui, },
        ),
      )
    } else if lower_app.has_prefix("clion") {
      Some(
        (
          "clion",
          { program: "/usr/bin/open", args: ["-a", bundle], mode: Gui, },
        ),
      )
    } else if lower_app.has_prefix("pycharm") {
      Some(
        (
          "pycharm",
          { program: "/usr/bin/open", args: ["-a", bundle], mode: Gui, },
        ),
      )
    } else if lower_app.has_prefix("phpstorm") {
      Some(
        (
          "phpstorm",
          { program: "/usr/bin/open", args: ["-a", bundle], mode: Gui, },
        ),
      )
    } else if lower_app.has_prefix("rubymine") {
      Some(
        (
          "rubymine",
          { program: "/usr/bin/open", args: ["-a", bundle], mode: Gui, },
        ),
      )
    } else if lower_app.has_prefix("rider") {
      Some(
        (
          "rider",
          { program: "/usr/bin/open", args: ["-a", bundle], mode: Gui, },
        ),
      )
    } else if lower_app.has_prefix("fleet") {
      Some(
        (
          "fleet",
          { program: "/usr/bin/open", args: ["-a", bundle], mode: Gui, },
        ),
      )
    } else {
      None
    }
    if mapped is Some((family, cmd)) && !seen_families.contains(family) {
      seen_families.push(family)
      found.push((family, cmd))
    }
  }
  pick_best_candidate(found, preferred_hints)
}

///|
fn match_linux_running_editor(
  process_lines : Array[String],
  preferred_hints : Array[String],
) -> EditorCommand? {
  let found : Array[(String, EditorCommand)] = []
  let seen_families : Array[String] = []
  for raw in process_lines {
    let line = raw.trim().to_owned()
    if line == "" {
      continue
    }
    let first = match line.split(" ").next() {
      Some(tok) => tok.to_owned()
      None => line
    }
    let stem = editor_stem_lower(first)
    let mapped : (String, String)? = match stem {
      "code" => Some(("code", "code"))
      "code-insiders" => Some(("code-insiders", "code-insiders"))
      "codium" | "vscodium" => Some(("codium", "codium"))
      "cursor" => Some(("cursor", "cursor"))
      "windsurf" => Some(("windsurf", "windsurf"))
      "antigravity" => Some(("antigravity", "antigravity"))
      "trae" => Some(("trae", "trae"))
      "kiro" => Some(("kiro", "kiro"))
      "zed" | "zed-editor" => Some(("zed", "zed"))
      "subl" | "sublime_text" => Some(("subl", "subl"))
      "webstorm" => Some(("webstorm", "webstorm"))
      "idea" => Some(("idea", "idea"))
      "clion" => Some(("clion", "clion"))
      "goland" => Some(("goland", "goland"))
      "rustrover" => Some(("rustrover", "rustrover"))
      "pycharm" => Some(("pycharm", "pycharm"))
      "phpstorm" => Some(("phpstorm", "phpstorm"))
      "rubymine" => Some(("rubymine", "rubymine"))
      "rider" => Some(("rider", "rider"))
      "fleet" => Some(("fleet", "fleet"))
      "kate" => Some(("kate", "kate"))
      "gedit" => Some(("gedit", "gedit"))
      "gnome-text-editor" => Some(("gnome-text-editor", "gnome-text-editor"))
      _ => None
    }
    if mapped is Some((family, bin)) && !seen_families.contains(family) {
      seen_families.push(family)
      found.push((family, { program: bin, args: [], mode: Gui, }))
    }
  }
  pick_best_candidate(found, preferred_hints)
}

///|
fn is_windows_host() -> Bool {
  @env.get_env_var("OS") == Some("Windows_NT")
}

///|
fn windows_comspec_path() -> String? {
  match @env.get_env_var("ComSpec") {
    Some(v) if v.trim() != "" => Some(v.trim().to_owned())
    _ =>
      match @env.get_env_var("COMSPEC") {
        Some(v) if v.trim() != "" => Some(v.trim().to_owned())
        _ => None
      }
  }
}

///|
fn has_illegal_batch_chars(value : String) -> Bool {
  value.contains("\r") || value.contains("\n") || value.contains("\u{0000}")
}

///|
/// When a Windows `.cmd` wrapper belongs to a known VS Code-family install
/// (e.g. `<install>/bin/code.cmd`), prefer the sibling `<install>/Code.exe`
/// for non-blocking GUI launches so no `cmd.exe` shim is needed.
async fn try_windows_sibling_gui_exe(program : String) -> String? {
  let slash = program.replace_all(old="\\", new="/")
  let stem = editor_stem_lower(slash)
  let sibling_name : String? = match stem {
    "code" => Some("Code.exe")
    "code-insiders" => Some("Code - Insiders.exe")
    "codium" | "vscodium" => Some("VSCodium.exe")
    "cursor" => Some("Cursor.exe")
    "windsurf" => Some("Windsurf.exe")
    "antigravity" => Some("Antigravity.exe")
    "trae" => Some("Trae.exe")
    "kiro" => Some("Kiro.exe")
    _ => None
  }
  guard sibling_name is Some(exe_name) else { return None }
  let bin_dir = @path.Path(slash).dirname()
  if bin_dir.basename().to_lower() != "bin" {
    return None
  }
  let candidate = bin_dir.dirname().join(@path.Path(exe_name)).to_string()
  if @fs.exists(candidate) {
    Some(candidate)
  } else {
    None
  }
}

///|
async fn run_capture_lines(
  program : String,
  args : Array[String],
) -> Array[String] {
  let out = @process.Cmd(program, args, no_console_window=true).run(
    stdin=Empty,
    stdout=Collect,
    stderr=Discard,
  ) catch {
    _ => return []
  }
  if out.exit_code != 0 {
    return []
  }
  @utf8.decode_lossy(out.stdout_binary())
  .replace_all(old="\r\n", new="\n")
  .split("\n")
  .map(line => line.trim().to_owned())
  .filter(line => line != "")
  .collect()
}

///|
async fn probe_command_on_path(name : String, windows : Bool) -> String? {
  let lines = if windows {
    run_capture_lines("where.exe", [name])
  } else {
    run_capture_lines("which", [name])
  }
  if lines.is_empty() {
    return None
  }
  if windows {
    for line in lines {
      let lower = line.to_lower()
      if lower.has_suffix(".exe") {
        return Some(line)
      }
    }
    for line in lines {
      let lower = line.to_lower()
      if lower.has_suffix(".cmd") || lower.has_suffix(".bat") {
        return Some(line)
      }
    }
  }
  Some(lines[0])
}

///|
async fn detect_running_gui_editor(
  preferred_hints : Array[String],
) -> EditorCommand? {
  if is_windows_host() {
    let paths = run_capture_lines("powershell.exe", [
      "-NoProfile", "-NonInteractive", "-Command", "[Console]::OutputEncoding=[System.Text.Encoding]::UTF8; Get-Process | Where-Object { $_.Path } | Select-Object -ExpandProperty Path -Unique",
    ])
    return match_windows_running_editor(paths, preferred_hints)
  }
  let uname_lines = run_capture_lines("uname", ["-s"])
  let is_darwin = !uname_lines.is_empty() && uname_lines[0] == "Darwin"
  if is_darwin {
    let lines = run_capture_lines("ps", ["-Ax", "-o", "comm="])
    match match_macos_running_editor(lines, preferred_hints) {
      Some(cmd) =>
        if cmd.program == "/usr/bin/open" || @fs.exists(cmd.program) {
          return Some(cmd)
        } else if extract_macos_app_bundle(cmd.program) is Some((bundle, _)) {
          return Some({
            program: "/usr/bin/open",
            args: ["-a", bundle],
            mode: Gui,
          })
        } else {
          return None
        }
      None => return None
    }
  }
  let lines = run_capture_lines("ps", ["-eo", "comm="])
  match_linux_running_editor(lines, preferred_hints)
}

///|
async fn probe_fallback_path_editors(
  preferred_hints : Array[String],
) -> EditorCommand? {
  let windows = is_windows_host()
  let candidates : Array[String] = []
  for hint in preferred_hints {
    push_unique_str(candidates, hint)
  }
  for
    name in [
      "code", "code-insiders", "cursor", "windsurf", "antigravity", "trae", "codium",
      "zed", "subl",
    ] {
    push_unique_str(candidates, name)
  }
  for name in candidates {
    if probe_command_on_path(name, windows) is Some(resolved) {
      if windows {
        if try_windows_sibling_gui_exe(resolved) is Some(exe) {
          return Some({ program: exe, args: [], mode: Gui, })
        }
      }
      return Some({ program: resolved, args: [], mode: Gui, })
    }
  }
  None
}

///|
/// Resolve the external editor to launch:
/// 1. Explicit env (`MOONSET_EDITOR`, `LAUNCH_EDITOR`, `VISUAL`, `EDITOR`)
/// 2. Currently running GUI editor (prioritizing the host IDE terminal if any)
/// 3. Common GUI code editors discovered on `PATH`
async fn resolve_editor_command() -> EditorCommand? {
  let env_lookup = fn(name) { @env.get_env_var(name) }
  if parse_editor_env(env_lookup) is Some(explicit) {
    return Some(explicit)
  }
  let preferred_hints = detect_terminal_host_hints(env_lookup)
  if is_windows_host() {
    if @env.get_env_var("VSCODE_GIT_ASKPASS_NODE") is Some(node_exe) &&
      canonical_windows_editor_family(node_exe) is Some(_) &&
      @fs.exists(node_exe) {
      return Some({ program: node_exe, args: [], mode: Gui, })
    }
  }
  if detect_running_gui_editor(preferred_hints) is Some(running) {
    return Some(running)
  }
  probe_fallback_path_editors(preferred_hints)
}

///|
async fn prepare_editor_exec(
  editor : EditorCommand,
  file_path : String,
) -> (String, Array[String])? {
  let mut program = editor.program
  let args = editor.args + [file_path]
  if is_windows_host() {
    let lower = program.to_lower()
    if !lower.has_suffix(".exe") &&
      !lower.has_suffix(".cmd") &&
      !lower.has_suffix(".bat") &&
      !program.contains("\\") &&
      !program.contains("/") {
      if probe_command_on_path(program, true) is Some(resolved) {
        program = resolved
      }
    }
    if editor.mode == Gui {
      if try_windows_sibling_gui_exe(program) is Some(exe) {
        return Some((exe, args))
      }
    }
    let resolved_lower = program.to_lower()
    if resolved_lower.has_suffix(".cmd") || resolved_lower.has_suffix(".bat") {
      guard windows_comspec_path() is Some(comspec) else { return None }
      if has_illegal_batch_chars(program) {
        return None
      }
      for arg in args {
        if has_illegal_batch_chars(arg) {
          return None
        }
      }
      return Some((comspec, ["/d", "/c", program] + args))
    }
  }
  Some((program, args))
}

///|
async fn launch_editor_command(
  editor : EditorCommand,
  file_path : String,
) -> Bool {
  guard prepare_editor_exec(editor, file_path) is Some((program, args)) else {
    return false
  }
  match editor.mode {
    Gui => {
      let proc = @process.spawn_orphan(
        program,
        args,
        stdin=Empty,
        stdout=Discard,
        stderr=Discard,
        no_console_window=true,
      ) catch {
        _ => return false
      }
      proc.close()
      true
    }
    Blocking => {
      let out = @process.Cmd(program, args).run(
        stdin=Inherit,
        stdout=Inherit,
        stderr=Inherit,
      ) catch {
        _ => return false
      }
      out.exit_code == 0
    }
  }
}

///|
/// Open `file_path` in the resolved external editor via parameterized argv
/// (never via shell interpolation, satisfying `SEC-001`).
async fn open_in_external_editor(file_path : String) -> Bool {
  guard resolve_editor_command() is Some(editor) else { return false }
  launch_editor_command(editor, file_path)
}

///|
fn extract_editor_summary(raw : String) -> String {
  raw
  .replace_all(old="\r\n", new="\n")
  .split("\n")
  .filter(line => !line.trim().has_prefix("#"))
  .map(line => line.to_owned())
  .collect()
  .join("\n")
  .trim()
  .to_owned()
}

///|
fn editor_template_contents(initial : String) -> String {
  let guidance = "# Please enter a summary for your changes.\n# Lines starting with '#' will be ignored.\n# An empty message aborts the editor.\n"
  if initial.trim() != "" {
    initial + "\n\n" + guidance
  } else {
    "\n\n" + guidance
  }
}

///|
/// Core interactive summary editing helper used by both real editor launches
/// and headless `VirtualTerminal` unit tests.
async fn edit_summary_with_launcher(
  session : @clack.Session,
  initial : String,
  mode : EditorMode,
  launch : async (String) -> Bool,
) -> EditorOutcome {
  let tmp = @fs.tmpdir(prefix="moonset-summary-") catch {
    _ => return EditorError
  }
  defer (@fs.remove(tmp, recursive=true) catch { _ => () })
  let draft_path = @path.Path(tmp).join(@path.Path("changeset.md")).to_string()
  @fs.write_text(draft_path, editor_template_contents(initial)) catch {
    _ => return EditorError
  }
  if !launch(draft_path) {
    return EditorError
  }
  if mode == Gui {
    match
      (@clack.confirm(
        "Opening external editor...",
        active_label="Continue",
        inactive_label="Cancel",
        initial_value=true,
        session~,
      ) catch {
        _ => return EditorError
      }) {
      Submitted(true) => ()
      Submitted(false) => return EditorEmpty
      Cancelled | StepBack => {
        @clack.cancel(session~) catch {
          _ => ()
        }
        return EditorCancelled
      }
    }
  }
  let raw = @fs.read_text(draft_path) catch { _ => return EditorError }
  let kept = extract_editor_summary(raw)
  if kept == "" {
    EditorEmpty
  } else {
    EditorResult(kept)
  }
}

///|
/// Open an external code editor to author a multi-line changeset summary.
/// `@clack.run_prompt` has already restored cooked terminal mode before this runs.
async fn edit_summary_in_editor(
  session : @clack.Session,
  initial : String,
) -> EditorOutcome {
  guard resolve_editor_command() is Some(editor) else { return EditorError }
  edit_summary_with_launcher(session, initial, editor.mode, async fn(path) {
    launch_editor_command(editor, path)
  })
}
