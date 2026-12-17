///|
fn build_clack_session(
  no_color : Bool,
  with_guide~ : Bool = true,
) -> @clack.Session {
  let color_level : @clack.ColorLevel = if terminal_color_enabled(
      no_color, false,
    ) {
    @clack.detect_color_level(is_tty=true, env_lookup=fn(name) {
      @env.get_env_var(name)
    })
  } else {
    None
  }
  @clack.Session(
    color_level~,
    non_interactive=Fail,
    with_guide~,
    cancel_message="Canceled... 👋",
  )
}

///|
fn assign_bump_stages(
  labels : Array[String],
  chosen : Array[Int32],
  major : Array[Int32],
  minor : Array[Int32],
) -> Array[@model.Change] {
  let changes : Array[@model.Change] = []
  for index in chosen {
    let bump = if major.contains(index) {
      @model.Major
    } else if minor.contains(index) {
      @model.Minor
    } else {
      @model.Patch
    }
    changes.push({ unit_id: labels[index], bump, })
  }
  changes
}

///|
/// Split `$VISUAL` / `$EDITOR` into executable + args without invoking a shell (`SEC-001`).
fn parse_editor_command() -> (String, Array[String])? {
  let raw = match @env.get_env_var("VISUAL") {
    Some(v) if v.trim() != "" => v.trim().to_owned()
    _ =>
      match @env.get_env_var("EDITOR") {
        Some(v) if v.trim() != "" => v.trim().to_owned()
        _ => return None
      }
  }
  let parts : Array[String] = []
  let current = StringBuilder()
  let mut in_single = false
  let mut in_double = false
  for ch in raw.to_array() {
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
  if parts.is_empty() {
    None
  } else {
    Some((parts[0], parts[1:].to_owned()))
  }
}

///|
/// Launch `$VISUAL`/`$EDITOR` on `file_path` via parameterized argv (never a shell).
async fn open_in_external_editor(file_path : String) -> Bool {
  guard parse_editor_command() is Some((program, base_args)) else {
    return false
  }
  let args = base_args + [file_path]
  let out = @process.Cmd(program, args).run(
    stdin=Empty,
    stdout=Collect,
    stderr=Collect,
  ) catch {
    _ => return false
  }
  out.exit_code == 0
}

///|
priv enum EditorOutcome {
  EditorResult(String)
  EditorEmpty
  EditorError
}

///|
/// Open an external editor to author a multi-line changeset summary.
/// `@clack.run_prompt` has already restored cooked terminal mode before this runs.
async fn edit_summary_in_editor(initial : String) -> EditorOutcome {
  guard parse_editor_command() is Some(_) else { return EditorError }
  let tmp = @fs.tmpdir(prefix="moonset-summary-") catch {
    _ => return EditorError
  }
  defer (@fs.remove(tmp, recursive=true) catch { _ => () })
  let draft_path = @path.Path(tmp).join(@path.Path("SUMMARY.md")).to_string()
  let header = if initial.trim() != "" {
    initial + "\n"
  } else {
    "\n\n# Please enter a summary for your changes.\n# An empty message aborts the editor.\n"
  }
  @fs.write_text(draft_path, header) catch {
    _ => return EditorError
  }
  if !open_in_external_editor(draft_path) {
    return EditorError
  }
  let raw = @fs.read_text(draft_path) catch { _ => return EditorError }
  let kept = raw
    .replace_all(old="\r\n", new="\n")
    .split("\n")
    .filter(line => !line.trim().has_prefix("#"))
    .map(line => line.to_owned())
    .collect()
    .join("\n")
    .trim()
    .to_owned()
  if kept == "" {
    EditorEmpty
  } else {
    EditorResult(kept)
  }
}

///|
fn normalize_rel_path(path : String) -> String {
  let slash = path.replace_all(old="\\", new="/").trim().to_owned()
  let trimmed = if slash.has_prefix("./") {
    slash[2:].to_owned()
  } else {
    slash
  }
  if trimmed == "." {
    ""
  } else if trimmed.has_suffix("/") {
    trimmed[:trimmed.length() - 1].to_owned()
  } else {
    trimmed
  }
}

///|
/// Determine which units have changed files by matching each changed path to
/// the most specific (longest root prefix) unit, ignoring changeset metadata.
fn compute_changed_flags(
  units : Array[@model.ReleaseUnit],
  changed_files : Array[String],
  changeset_directory~ : String = ".changeset",
) -> Array[Bool] {
  let flags = Array::make(units.length(), false)
  if changed_files.is_empty() || units.is_empty() {
    return flags
  }
  let cs_dir = normalize_rel_path(changeset_directory)
  let unit_roots = units.map(u => normalize_rel_path(u.root))
  for raw_file in changed_files {
    let file = normalize_rel_path(raw_file)
    if file == "" ||
      file == ".moonset" ||
      file.has_prefix(".moonset/") ||
      (cs_dir != "" && (file == cs_dir || file.has_prefix(cs_dir + "/"))) {
      continue
    }
    let mut best_len : Int32 = -1
    let mut matched : Array[Int32] = []
    for i, uroot in unit_roots {
      let hits = if uroot == "" {
        true
      } else {
        file == uroot || file.has_prefix(uroot + "/")
      }
      if hits {
        let root_len = uroot.length()
        if root_len > best_len {
          best_len = root_len
          matched = [i]
        } else if root_len == best_len {
          matched.push(i)
        }
      }
    }
    for idx in matched {
      flags[idx] = true
    }
  }
  flags
}

///|
fn sorted_units(
  units : Array[@model.ReleaseUnit],
  changed_files : Array[String],
  changeset_directory~ : String = ".changeset",
  is_mixed~ : Bool = false,
) -> (Array[@model.ReleaseUnit], Array[Bool]) {
  let raw_flags = compute_changed_flags(
    units,
    changed_files,
    changeset_directory~,
  )
  let changed_group : Array[@model.ReleaseUnit] = []
  let unchanged_group : Array[@model.ReleaseUnit] = []
  for i, unit in units {
    if raw_flags[i] {
      changed_group.push(unit)
    } else {
      unchanged_group.push(unit)
    }
  }
  let key_fn = (u : @model.ReleaseUnit) => {
    if is_mixed {
      u.id
    } else {
      u.native_name
    }
  }
  changed_group.sort_by((a, b) => key_fn(a).compare(key_fn(b)))
  unchanged_group.sort_by((a, b) => key_fn(a).compare(key_fn(b)))
  let ordered : Array[@model.ReleaseUnit] = []
  let flags : Array[Bool] = []
  for unit in changed_group {
    ordered.push(unit)
    flags.push(true)
  }
  for unit in unchanged_group {
    ordered.push(unit)
    flags.push(false)
  }
  (ordered, flags)
}

///|
async fn git_best_effort(cwd : String, args : Array[String]) -> String? {
  let out = @process.Cmd("git", args, cwd~).run(
    stdin=Empty,
    stdout=Collect,
    stderr=Collect,
  ) catch {
    _ => return None
  }
  if out.exit_code != 0 {
    None
  } else {
    Some(@utf8.decode_lossy(out.stdout_binary()))
  }
}

///|
/// Best-effort changed-file detection for interactive `moonset add` (combining
/// branch commits against `--since` or `baseBranch` with working-tree edits and
/// untracked files, matching `@changesets/cli` behavior). Never fails.
async fn detect_add_changed_files(
  root : String,
  base_branch : String,
  explicit_since : String?,
) -> Array[String] {
  guard git_best_effort(root, ["rev-parse", "--show-toplevel"]) is Some(raw_top) else {
    return []
  }
  let top = raw_top.trim().to_owned()
  if top == "" {
    return []
  }
  let git_root = @fs.realpath(top) catch { _ => top }
  let norm_root = @fs.realpath(root) catch { _ => root }
  let domain_prefix = normalize_rel_path(
    @path.Path(norm_root).relative(base=@path.Path(git_root)).to_string(),
  )
  let candidates : Array[String] = match explicit_since {
    Some(r) if r.trim() != "" => [r.trim().to_owned()]
    _ =>
      if base_branch.trim() != "" {
        [
          base_branch.trim().to_owned(),
          "origin/" + base_branch.trim().to_owned(),
        ]
      } else {
        []
      }
  }
  let mut diff_base : String? = None
  for candidate in candidates {
    match
      git_best_effort(git_root, [
        "rev-parse",
        "--verify",
        "--end-of-options",
        candidate + "^{commit}",
      ]) {
      Some(ref_sha) if ref_sha.trim() != "" =>
        match
          git_best_effort(git_root, [
            "merge-base",
            ref_sha.trim().to_owned(),
            "HEAD",
          ]) {
          Some(mb) if mb.trim() != "" => {
            diff_base = Some(mb.trim().to_owned())
            break
          }
          _ => ()
        }
      _ => ()
    }
  }
  let raw_paths : Array[String] = []
  let diff_out = match diff_base {
    Some(base) =>
      git_best_effort(git_root, ["diff", "--name-only", "-z", base, "--"])
    None =>
      git_best_effort(git_root, ["diff", "--name-only", "-z", "HEAD", "--"])
  }
  if diff_out is Some(text) {
    for entry in text.split("\u{0000}") {
      let item = entry.to_owned()
      if item != "" {
        raw_paths.push(item)
      }
    }
  }
  if git_best_effort(git_root, [
      "ls-files", "--others", "--exclude-standard", "-z",
    ])
    is Some(untracked) {
    for entry in untracked.split("\u{0000}") {
      let item = entry.to_owned()
      if item != "" {
        raw_paths.push(item)
      }
    }
  }
  let changed : Array[String] = []
  for raw in raw_paths {
    let path = normalize_rel_path(raw)
    if path == "" {
      continue
    }
    let rel = if domain_prefix == "" {
      Some(path)
    } else if path.has_prefix(domain_prefix + "/") {
      Some(path[domain_prefix.length() + 1:].to_owned())
    } else {
      None
    }
    if rel is Some(domain_path) && !changed.contains(domain_path) {
      changed.push(domain_path)
    }
  }
  changed
}

///|
fn is_pre_one_zero_version(version : String) -> Bool {
  let v = version.trim().to_owned()
  let clean = if v.has_prefix("v") { v[1:].to_owned() } else { v }
  clean.has_prefix("0.")
}

///|
priv enum SummaryPromptResult {
  SummarySubmitted(String)
  SummaryOpenEditor(String)
  SummaryCancelled
}

///|
/// Prompt for a changeset summary using `@core.TextModel`, intercepting `Ctrl+E`
/// and empty `Enter` (when `$VISUAL`/`$EDITOR` is configured) to erase the
/// active prompt frame cleanly before handing the terminal to the editor.
async fn ask_summary_text(
  session : @clack.Session,
  message : String,
  has_editor~ : Bool,
) -> SummaryPromptResult {
  let placeholder : String? = if has_editor {
    Some("  (submit nothing to open an external editor)")
  } else {
    None
  }
  let validate : ((String) -> String?)? = if has_editor {
    None
  } else {
    Some(fn(s) { if s.trim() == "" { Some("Can't be empty.") } else { None } })
  }
  let model = @core.TextModel(
    message,
    placeholder?,
    validate?,
    with_guide=session.with_guide,
  )
  let open_editor = Ref(false)
  let adapter = @core.PromptAdapter(
    on_key=fn(ev, allow_back) {
      if has_editor && ev.ctrl && (ev.code == End || ev.code == Char('e')) {
        open_editor.val = true
        Some(Submitted(model.value()))
      } else if has_editor && ev.code == Enter && model.value().trim() == "" {
        open_editor.val = true
        Some(Submitted(""))
      } else {
        model.on_key(ev, allow_back~)
      }
    },
    view=fn() {
      if open_editor.val {
        {
          phase: Submitted,
          message: "",
          body: CustomLines(
            header=[],
            lines=[],
            cursor_line=None,
            footer=[],
            clear_on_submit=true,
          ),
          submitted_summary: None,
          with_guide: false,
          max_rows: None,
        }
      } else {
        model.view()
      }
    },
  )
  match @clack.run_prompt(adapter, session~) {
    Submitted(val) =>
      if open_editor.val {
        SummaryOpenEditor(val)
      } else {
        SummarySubmitted(val)
      }
    Cancelled | StepBack => {
      @clack.cancel(session~)
      SummaryCancelled
    }
  }
}

///|
async fn ask_required_summary(
  session : @clack.Session,
  message : String,
) -> String? {
  match
    @clack.text(
      message,
      validate=fn(s) {
        if s.trim() == "" {
          Some("Can't be empty.")
        } else {
          None
        }
      },
      session~,
    ) {
    Submitted(s) => Some(s.trim().to_owned())
    Cancelled | StepBack => {
      @clack.cancel(session~)
      None
    }
  }
}

///|
async fn confirm_first_major_release(
  session : @clack.Session,
  display_name : String,
) -> Bool? {
  let color = session.styler.enabled()
  let body = "The " +
    style_red("major", color) +
    " version of " +
    style_blue(display_name, color) +
    " will be its " +
    style_red("first major release", color) +
    " (1.0.0).\n" +
    "If you are unsure if this is correct, contact the package's maintainers " +
    style_red("before committing this changeset", color) +
    "."
  @clack.note(
    style_yellow("IMPORTANT", color),
    body,
    format=fn(line) { style_white(line, color) },
    session~,
  )
  match
    @clack.confirm(
      "Are you sure you want to release the " +
      style_red("first major version", color) +
      " of " +
      style_blue(display_name, color) +
      "?",
      initial_value=true,
      session~,
    ) {
    Submitted(v) => Some(v)
    Cancelled | StepBack => {
      @clack.cancel(session~)
      None
    }
  }
}

///|
fn package_option_hint(unit : @model.ReleaseUnit, is_mixed : Bool) -> String? {
  let tags : Array[String] = []
  if unit.visibility == @model.Private {
    tags.push("private")
  }
  if is_mixed && !unit.publish {
    tags.push("no-publish")
  }
  if tags.is_empty() {
    None
  } else {
    Some(tags.join(", "))
  }
}

///|
/// Interactive TUI for `moonset add` powered by `unmbt/clack` (`@clack/prompts` parity).
async fn interactive_add(
  options : Options,
  loaded : @workspace.LoadedWorkspace,
) -> Int32 {
  let session = build_clack_session(options.no_color, with_guide=true)
  interactive_add_with_session(options, loaded, session)
}

///|
async fn interactive_add_with_session(
  options : Options,
  loaded : @workspace.LoadedWorkspace,
  session : @clack.Session,
  has_editor? : Bool,
) -> Int32 {
  let color = session.styler.enabled()
  let ignored_ids = @engine.resolve_ignored_units(
    loaded.snapshot.config,
    loaded.snapshot.units,
  )
  let eligible_units = loaded.snapshot.units.filter(unit => {
    !ignored_ids.contains(unit.id) &&
    unit.version is Some(_) &&
    (
      unit.visibility != @model.Private ||
      loaded.snapshot.config.private_packages.version
    )
  })
  if eligible_units.is_empty() {
    raise @model.Invalid(
      @model.diagnostic("empty-workspace", "No versionable packages found"),
    )
  }
  let is_mixed = loaded.snapshot.config.is_mixed()
  let detected_changed = if loaded.snapshot.changed_files.is_empty() {
    detect_add_changed_files(
      loaded.snapshot.root,
      loaded.snapshot.config.base_branch,
      options.since,
    )
  } else {
    loaded.snapshot.changed_files
  }
  let (ordered_units, changed_flags) = sorted_units(
    eligible_units,
    detected_changed,
    changeset_directory=loaded.changeset_directory,
    is_mixed~,
  )
  let unit_ids = ordered_units.map(u => u.id)
  let display_names = ordered_units.map(u => {
    if is_mixed {
      u.id
    } else {
      u.native_name
    }
  })
  let versions = ordered_units.map(u => u.version.unwrap_or("0.0.0"))
  let pkg_ver_labels = ordered_units.mapi((i, _) => {
    style_bold(display_names[i], color) + "@" + style_bold(versions[i], color)
  })
  let pkg_ver_plain = ordered_units.mapi((i, _) => {
    display_names[i] + "@" + versions[i]
  })
  let editor_available = match has_editor {
    Some(v) => v
    None => parse_editor_command() is Some(_)
  }

  @clack.intro("🌙 moonset v" + cli_version(), session~)

  let chosen_indices : Array[Int32] = if ordered_units.length() == 1 {
    [0]
  } else {
    let changed_opts : Array[@clack.SelectOption[Int32]] = []
    let unchanged_opts : Array[@clack.SelectOption[Int32]] = []
    for i, changed in changed_flags {
      let opt = @clack.SelectOption(
        i,
        display_names[i],
        hint?=package_option_hint(ordered_units[i], is_mixed),
      )
      if changed {
        changed_opts.push(opt)
      } else {
        unchanged_opts.push(opt)
      }
    }
    let groups : Array[@clack.GroupOption[Int32]] = []
    if !changed_opts.is_empty() {
      groups.push(@clack.GroupOption("changed packages", changed_opts))
    }
    if !unchanged_opts.is_empty() {
      groups.push(@clack.GroupOption("unchanged packages", unchanged_opts))
    }
    match
      @clack.group_multiselect(
        "Which packages were affected by the changes you made?",
        groups,
        required=true,
        session~,
      ) {
      Submitted(indices) => {
        let sorted = indices.copy()
        sorted.sort_by((a, b) => display_names[a].compare(display_names[b]))
        sorted
      }
      Cancelled | StepBack => {
        @clack.cancel(session~)
        return 130
      }
    }
  }
  if chosen_indices.is_empty() {
    return 2
  }

  let selected : Array[@model.Change] = []
  let selected_display : Array[(String, @model.Bump)] = []

  if ordered_units.length() == 1 {
    let bump_options : Array[@clack.SelectOption[@model.Bump]] = [
      @clack.SelectOption(
        @model.Patch,
        "patch",
        hint=style_semver_hint_inner("patch", color),
      ),
      @clack.SelectOption(
        @model.Minor,
        "minor",
        hint=style_semver_hint_inner("minor", color),
      ),
      @clack.SelectOption(
        @model.Major,
        "major",
        hint=style_semver_hint_inner("major", color),
      ),
    ]
    let mut initial_index : Int32 = 0
    let mut chosen_bump : @model.Bump? = None
    while chosen_bump is None {
      match
        @clack.select(
          "What kind of change is this for " +
          style_blue(display_names[0], color) +
          "? " +
          style_gray("(current version is " + versions[0] + ")", color),
          bump_options,
          initial_index~,
          show_instructions=false,
          session~,
        ) {
        Cancelled | StepBack => {
          @clack.cancel(session~)
          return 130
        }
        Submitted(candidate) => {
          initial_index = match candidate {
            @model.Patch => 0
            @model.Minor => 1
            @model.Major => 2
            @model.None => 0
          }
          if candidate == @model.Major && is_pre_one_zero_version(versions[0]) {
            match confirm_first_major_release(session, display_names[0]) {
              None => return 130
              Some(true) => chosen_bump = Some(@model.Major)
              Some(false) => initial_index = 0
            }
          } else {
            chosen_bump = Some(candidate)
          }
        }
      }
    }
    let bump = chosen_bump.unwrap()
    selected.push({ unit_id: unit_ids[0], bump, })
    selected_display.push((display_names[0], bump))
  } else {
    let mut remaining = chosen_indices.copy()
    let major_indices : Array[Int32] = []
    let minor_indices : Array[Int32] = []

    let major_opts = remaining.map(i => @clack.SelectOption(i, pkg_ver_plain[i]))
    match
      @clack.group_multiselect(
        style_bold(
          "Which packages should have a " +
          style_red("major", color) +
          " " +
          style_semver_hint("major", color) +
          " bump?",
          color,
        ),
        [@clack.GroupOption("all packages", major_opts)],
        required=false,
        session~,
      ) {
      Cancelled | StepBack => {
        @clack.cancel(session~)
        return 130
      }
      Submitted(major_selected) =>
        for index in major_selected {
          let approved = if is_pre_one_zero_version(versions[index]) {
            match confirm_first_major_release(session, display_names[index]) {
              None => return 130
              Some(ok) => ok
            }
          } else {
            true
          }
          if approved {
            major_indices.push(index)
          }
        }
    }
    remaining = remaining.filter(index => !major_indices.contains(index))

    if !remaining.is_empty() {
      let minor_opts = remaining.map(i => {
        @clack.SelectOption(i, pkg_ver_plain[i])
      })
      match
        @clack.group_multiselect(
          style_bold(
            "Which packages should have a " +
            style_green("minor", color) +
            " " +
            style_semver_hint("minor", color) +
            " bump?",
            color,
          ),
          [@clack.GroupOption("all packages", minor_opts)],
          required=false,
          session~,
        ) {
        Cancelled | StepBack => {
          @clack.cancel(session~)
          return 130
        }
        Submitted(minor_selected) =>
          for index in minor_selected {
            minor_indices.push(index)
          }
      }
      remaining = remaining.filter(index => !minor_indices.contains(index))
    }

    if !remaining.is_empty() {
      let patch_list = remaining.map(i => pkg_ver_labels[i]).join(", ")
      @clack.log_info(
        "The following packages will be " +
        style_blue("patch", color) +
        " " +
        style_semver_hint("patch", color) +
        " bumped:\n" +
        style_gray(patch_list, color),
        session~,
      )
    }

    let staged_changes = assign_bump_stages(
      unit_ids, chosen_indices, major_indices, minor_indices,
    )
    for i, change in staged_changes {
      selected.push(change)
      let idx = chosen_indices[i]
      selected_display.push((display_names[idx], change.bump))
    }
  }

  let final_summary = match options.summary {
    Some(pre_summary) if pre_summary.trim() != "" =>
      pre_summary.trim().to_owned()
    _ =>
      match
        ask_summary_text(
          session,
          "Please enter a summary for this change (this will be in the changelogs).",
          has_editor=editor_available,
        ) {
        SummaryCancelled => return 130
        SummarySubmitted(entered) => entered.trim().to_owned()
        SummaryOpenEditor(draft) =>
          match edit_summary_in_editor(draft) {
            EditorResult(edited) => edited
            EditorEmpty =>
              match
                ask_required_summary(
                  session, "Did not find a summary in the edited file. Please enter one:",
                ) {
                Some(s) => s
                None => return 130
              }
            EditorError =>
              match
                ask_required_summary(
                  session,
                  style_red(
                    "An error happened using external editor. Please type your summary here:",
                    color,
                  ),
                ) {
                Some(s) => s
                None => return 130
              }
          }
      }
  }

  let major_names : Array[String] = []
  let minor_names : Array[String] = []
  let patch_names : Array[String] = []
  for item in selected_display {
    let (name, bump) = item
    match bump {
      @model.Major => major_names.push(name)
      @model.Minor => minor_names.push(name)
      @model.Patch => patch_names.push(name)
      @model.None => ()
    }
  }
  let summary_lines = [style_bold("Summary of changesets:", color)]
  if !major_names.is_empty() {
    summary_lines.push(
      style_bump("major", color) + ":  " + major_names.join(", "),
    )
  }
  if !minor_names.is_empty() {
    summary_lines.push(
      style_bump("minor", color) + ":  " + minor_names.join(", "),
    )
  }
  if !patch_names.is_empty() {
    summary_lines.push(
      style_bump("patch", color) + ":  " + patch_names.join(", "),
    )
  }
  @clack.log_success(summary_lines.join("\n"), session~)

  if ordered_units.length() > 1 {
    @clack.note(
      "NOTE",
      "All packages that depend on these whose required versions will be incompatible will also be " +
      style_blue("patch", color) +
      " bumped when this changeset is applied.",
      session~,
    )
  }

  let text = @engine.format_changeset(@model.ChangesetDraft::{
    releases: selected,
    summary: final_summary,
  })
  let (_, written) = write_unique_changeset(
    loaded.snapshot.root,
    loaded.changeset_directory,
    options.id,
    text,
  )
  let rel_written = @path.Path(written)
    .relative(base=@path.Path(loaded.snapshot.root))
    .to_string()
    .replace_all(old="\\", new="/")
  ignore(
    @executor.format_files(
      loaded.snapshot.root,
      loaded.snapshot.config,
      [rel_written],
      no_format=options.no_format,
    ),
  )
  let mut committed = false
  if !options.no_commit &&
    (
      loaded.snapshot.config.commit.mode == @model.CommitMode::Add ||
      loaded.snapshot.config.commit.mode == @model.CommitMode::Both
    ) {
    committed = @executor.commit_changes(
      loaded.snapshot.root,
      [rel_written],
      loaded.snapshot.config.commit.add_message,
    )
  }
  if options.open_editor {
    ignore(open_in_external_editor(written))
  }
  if !options.quiet {
    let has_major = !major_names.is_empty()
    if has_major {
      @clack.note(
        style_yellow("IMPORTANT", color),
        "This Changeset includes a major change and we STRONGLY recommend adding more information to the changeset:\n" +
        "  WHAT the breaking change is\n" +
        "  WHY the change was made\n" +
        "  HOW a consumer should update their code",
        format=fn(line) { style_white(line, color) },
        session~,
      )
    }
    let rel_from_cwd = @path.Path(written)
      .relative(base=@path.Path(options.cwd))
      .to_string()
    let final_lines : Array[String] = [
      style_green(
        if committed {
          "Changeset added and committed!"
        } else {
          "Changeset added - you can now commit it!"
        },
        color,
      ),
    ]
    if !has_major {
      final_lines.push(
        style_green(
          "If you want to modify or expand on the changeset summary, you can find it here:",
          color,
        ),
      )
    }
    final_lines.push(style_blue(rel_from_cwd, color))
    @clack.log_success(final_lines.join("\n"), session~)
  }
  0
}
