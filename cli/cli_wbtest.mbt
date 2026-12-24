///|
test "arguments parse pre tag, doctor, publish flags, and tag format without conflicts" {
  let pre_enter = arguments(["pre", "enter", "alpha", "--initial-version"])
  assert_eq(pre_enter.command, "pre")
  assert_eq(pre_enter.pre_action, Some("enter"))
  assert_eq(pre_enter.pre_tag, Some("alpha"))
  assert_true(pre_enter.initial_version)

  let tag_json = arguments([
    "tag", "--format", "json", "--tag-format", "{ecosystem}/{name}@{version}", "--push",
  ])
  assert_eq(tag_json.command, "tag")
  assert_true(tag_json.json)
  assert_eq(tag_json.tag_format, "{ecosystem}/{name}@{version}")
  assert_true(tag_json.tag_push)

  let tag_compat = arguments(["tag", "v{version}"]) catch {
    _ => arguments(["tag", "--format", "v{version}"])
  }
  assert_eq(tag_compat.tag_format, "v{version}")
  assert_true(!tag_compat.json)

  let ver_short = arguments(["-V"])
  assert_eq(ver_short.command, "version-info")
  let ver_long = arguments(["--version"])
  assert_eq(ver_long.command, "version-info")
  assert_true(cli_version() != "" && cli_version() != "0.0.0")

  let doc = arguments(["doctor", "--registry", "--output", "json"])
  assert_eq(doc.command, "doctor")
  assert_true(doc.check_registry)
  assert_true(doc.json)

  let pub_opts = arguments([
    "publish", "--only", "npm:@acme/a,moonbit:acme/b", "--registry", "https://registry.npmjs.org",
    "--tag", "next", "--retry", "2", "--allow-uncommitted", "--no-tag", "--yes",
  ])
  assert_eq(pub_opts.only, ["npm:@acme/a", "moonbit:acme/b"])
  assert_eq(pub_opts.registry, Some("https://registry.npmjs.org"))
  assert_eq(pub_opts.dist_tag, Some("next"))
  assert_eq(pub_opts.retry, 2)
  assert_true(pub_opts.allow_uncommitted)
  assert_true(pub_opts.no_tag)
  assert_true(pub_opts.yes)

  assert_true(
    !wants_json_output(["add", "--package", "acme/a", "--summary", "json"]),
  )
  assert_true(
    !wants_json_output(["add", "--package", "acme/a", "--summary", "doctor"]),
  )
  let doc_reordered = arguments(["--registry", "doctor", "--fix", "--json"])
  assert_eq(doc_reordered.command, "doctor")
  assert_true(doc_reordered.check_registry)
  assert_true(doc_reordered.fix)
  assert_true(doc_reordered.json)
  assert_true(wants_json_output(["status", "--output", "json"]))
  assert_true(wants_json_output(["publish-plan"]))

  let md_status = arguments([
    "status", "--since", "main", "--output", "markdown", "--head-repo", "unmbt/moonset",
    "--head-ref", "feat/bot",
  ])
  assert_eq(md_status.command, "status")
  assert_true(md_status.markdown)
  assert_true(!md_status.json)
  assert_eq(md_status.head_repo, Some("unmbt/moonset"))
  assert_eq(md_status.head_ref, Some("feat/bot"))
  assert_true(wants_markdown_output(["status", "--output", "markdown"]))
  assert_true(
    !wants_markdown_output(["add", "--package", "a", "--summary", "markdown"]),
  )
  let rejected_yaml = try {
    ignore(arguments(["status", "--output", "yaml"]))
    false
  } catch {
    @model.Invalid(_) => true
    _ => false
  }
  assert_true(rejected_yaml)
  let rejected_conflict = try {
    ignore(arguments(["status", "--json", "--output", "markdown"]))
    false
  } catch {
    @model.Invalid(_) => true
    _ => false
  }
  assert_true(rejected_conflict)
}

///|
async test "clack-backed interactive_init writes guideless config and handles cancellation" {
  let root = @fs.tmpdir(prefix="moonset-clack-init-")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  let config_path = @path.Path(root)
    .join(@path.Path(".changeset/config.json"))
    .to_string()
  let dir = @path.Path(config_path).dirname().to_string()
  let opts = { ..arguments(["init"]), cwd: root, no_color: true, }

  // Cancel immediately at first confirm -> exit 130 with cancel message, no config written
  let cancel_vt = @clack.VirtualTerminal([b"\x03"], tty=true)
  let cancel_session = @clack.Session(
    term=cancel_vt,
    color_level=None,
    with_guide=false,
    cancel_message="Canceled... 👋",
  )
  let cancel_code = interactive_init_with_session(
    opts, config_path, dir, cancel_session,
  )
  assert_eq(cancel_code, 130)
  assert_true(cancel_vt.all_output().contains("Canceled... 👋"))
  assert_true(!@fs.exists(config_path))

  // Full guideless flow: use_github=Yes ('y' submits immediately), repo="unmbt/demo", auto_commit=No (default Enter), access=Public (Down + Enter), base_branch="develop"
  let vt = @clack.VirtualTerminal(
    [b"y", b"unmbt/demo", b"\r", b"\r", b"\x1b[B", b"\r", b"develop", b"\r"],
    tty=true,
  )
  let session = @clack.Session(
    term=vt,
    color_level=None,
    with_guide=false,
    cancel_message="Canceled... 👋",
  )
  let code = interactive_init_with_session(opts, config_path, dir, session)
  assert_eq(code, 0)
  let out = vt.all_output()
  assert_true(out.contains("moonset v"))
  assert_true(out.contains("Changesets initialization is complete."))
  assert_true(!out.contains("│"))
  assert_true(!out.contains("┌"))
  assert_true(!out.contains("└"))
  assert_true(!vt.in_raw_mode())
  let parsed = @engine.parse_config(@fs.read_text(config_path))
  assert_eq(parsed.changelog.generator, "github")
  assert_eq(parsed.github.repo, Some("unmbt/demo"))
  assert_eq(parsed.commit.mode, @model.CommitMode::Never)
  assert_eq(parsed.access, @model.Access::Public)
  assert_eq(parsed.base_branch, "develop")
}

///|
async test "clack-backed interactive_add handles single-pkg 0.x major guard, multi-pkg staged bumps, and Ctrl+E editor handoff" {
  // 1. Ctrl+E and empty-Enter editor handoff via PromptAdapter(TextModel)
  let vt_ctrl_e = @clack.VirtualTerminal([b"draft text", b"\x05"], tty=true)
  let s_ctrl_e = @clack.Session(
    term=vt_ctrl_e,
    color_level=None,
    cancel_message="Canceled... 👋",
  )
  match ask_summary_text(s_ctrl_e, "Please enter a summary", has_editor=true) {
    SummaryOpenEditor(draft) => assert_eq(draft, "draft text")
    _ => fail("expected SummaryOpenEditor on Ctrl+E")
  }
  assert_true(!vt_ctrl_e.in_raw_mode())

  let vt_empty = @clack.VirtualTerminal([b"\r"], tty=true)
  let s_empty = @clack.Session(
    term=vt_empty,
    color_level=None,
    cancel_message="Canceled... 👋",
  )
  match ask_summary_text(s_empty, "Please enter a summary", has_editor=true) {
    SummaryOpenEditor(draft) => assert_eq(draft, "")
    _ => fail("expected SummaryOpenEditor on empty Enter")
  }

  // 2. Single-package 0.x: select Major, decline first-major confirm, then pick Minor + summary
  let single_root = @fs.tmpdir(prefix="moonset-clack-add-single-")
  defer (@fs.remove(single_root, recursive=true) catch { _ => () })
  @fs.mkdir(
    @path.Path(single_root).join(@path.Path(".changeset")).to_string(),
    recursive=true,
    allow_existing=true,
  )
  let single_unit = @model.ReleaseUnit::{
    id: "moonbit:acme/app",
    native_name: "acme/app",
    ecosystem: @model.MoonBit,
    workspace_id: "main",
    root: "",
    manifest: "moon.mod",
    version_path: "moon.mod",
    version_field: "version",
    version: Some("0.2.0"),
    version_span: None,
    visibility: @model.Public,
    publish: true,
    publish_config: None,
    dependencies: [],
  }
  let single_loaded = @workspace.LoadedWorkspace::{
    snapshot: @model.WorkspaceSnapshot::{
      root: single_root,
      workspaces: [],
      units: [single_unit],
      ownership: [],
      unmanaged: [],
      config: @model.Config::default(),
      sources: {},
      changed_files: ["src/lib.mbt"],
      warnings: [],
      git_head: None,
    },
    changesets: [],
    pre: None,
    changeset_directory: ".changeset",
    changeset_commits: {},
  }
  let single_opts = {
    ..arguments(["add", "--id", "single-minor", "--no-format", "--no-commit"]),
    cwd: single_root,
    no_color: true,
  }
  // Down x2 -> Major, Enter -> Confirm(default Yes) -> 'n' (declines & submits immediately) -> Down -> Minor, Enter -> summary + Enter
  let vt_single = @clack.VirtualTerminal(
    [b"\x1b[B", b"\x1b[B", b"\r", b"n", b"\x1b[B", b"\r", b"Add feature", b"\r"],
    tty=true,
  )
  let s_single = @clack.Session(
    term=vt_single,
    color_level=None,
    with_guide=true,
    cancel_message="Canceled... 👋",
  )
  let single_code = interactive_add_with_session(
    single_opts,
    single_loaded,
    s_single,
    has_editor=false,
  )
  assert_eq(single_code, 0)
  let single_out = vt_single.all_output()
  assert_true(single_out.contains("IMPORTANT"))
  assert_true(single_out.contains("Summary of changesets:"))
  assert_true(single_out.contains("minor:  acme/app"))
  let single_cs = @fs.read_text(
    @path.Path(single_root)
    .join(@path.Path(".changeset/single-minor.md"))
    .to_string(),
  )
  assert_true(single_cs.contains("\"moonbit:acme/app\": minor"))
  assert_true(single_cs.contains("Add feature"))

  // 3. Multi-package staged flow: changed/unchanged groups -> skip major -> pick minor for first -> remaining auto patch
  let multi_root = @fs.tmpdir(prefix="moonset-clack-add-multi-")
  defer (@fs.remove(multi_root, recursive=true) catch { _ => () })
  @fs.mkdir(
    @path.Path(multi_root).join(@path.Path(".changeset")).to_string(),
    recursive=true,
    allow_existing=true,
  )
  let mk_unit = (name : String, dir : String, ver : String) => @model.ReleaseUnit::{
    id: "moonbit:" + name,
    native_name: name,
    ecosystem: @model.MoonBit,
    workspace_id: "main",
    root: dir,
    manifest: dir + "/moon.mod",
    version_path: dir + "/moon.mod",
    version_field: "version",
    version: Some(ver),
    version_span: None,
    visibility: @model.Public,
    publish: true,
    publish_config: None,
    dependencies: [],
  }
  let multi_loaded = @workspace.LoadedWorkspace::{
    snapshot: @model.WorkspaceSnapshot::{
      root: multi_root,
      workspaces: [],
      units: [
        mk_unit("acme/core", "packages/core", "1.0.0"),
        mk_unit("acme/utils", "packages/utils", "1.2.0"),
      ],
      ownership: [],
      unmanaged: [],
      config: @model.Config::default(),
      sources: {},
      changed_files: ["packages/core/lib.mbt"],
      warnings: [],
      git_head: None,
    },
    changesets: [],
    pre: None,
    changeset_directory: ".changeset",
    changeset_commits: {},
  }
  let multi_opts = {
    ..arguments(["add", "--id", "multi-stage", "--no-format", "--no-commit"]),
    cwd: multi_root,
    no_color: true,
  }
  // Step 1 (packages): 'a' selects all, Enter confirms
  // Step 2 (major): Enter skips
  // Step 3 (minor): Down (move from "all packages" header to acme/core@1.0.0), Space (select), Enter
  // Step 4 (summary): "修复 中文摘要" + Enter
  let vt_multi = @clack.VirtualTerminal(
    [
      b"a",
      b"\r",
      b"\r",
      b"\x1b[B",
      b" ",
      b"\r",
      @utf8.encode("修复 中文摘要"),
      b"\r",
    ],
    tty=true,
  )
  let s_multi = @clack.Session(
    term=vt_multi,
    color_level=None,
    with_guide=true,
    cancel_message="Canceled... 👋",
  )
  let multi_code = interactive_add_with_session(
    multi_opts,
    multi_loaded,
    s_multi,
    has_editor=false,
  )
  assert_eq(multi_code, 0)
  let multi_out = vt_multi.all_output()
  assert_true(multi_out.contains("changed packages"))
  assert_true(multi_out.contains("unchanged packages"))
  assert_true(multi_out.contains("The following packages will be patch"))
  assert_true(multi_out.contains("NOTE"))
  assert_true(multi_out.contains("minor:  acme/core"))
  assert_true(multi_out.contains("patch:  acme/utils"))
  let multi_cs = @fs.read_text(
    @path.Path(multi_root)
    .join(@path.Path(".changeset/multi-stage.md"))
    .to_string(),
  )
  assert_true(multi_cs.contains("\"moonbit:acme/core\": minor"))
  assert_true(multi_cs.contains("\"moonbit:acme/utils\": patch"))
  assert_true(multi_cs.contains("修复 中文摘要"))

  let staged = assign_bump_stages(["a", "b", "c"], [0, 1, 2], [0], [1])
  assert_true(staged[0].bump == @model.Major)
  assert_true(staged[1].bump == @model.Minor)
  assert_true(staged[2].bump == @model.Patch)
}

///|
test "clack styling, visual width, changed-package detection, and NO_COLOR policy" {
  assert_eq(@clack.display_width("abc"), 3)
  assert_eq(@clack.display_width("中文"), 4)
  assert_eq(@clack.display_width("Ａ"), 2)
  assert_eq(@clack.display_width("e\u{0301}"), 1)
  assert_eq(@clack.display_width("✓"), 1)
  assert_eq(@clack.display_width("✗"), 1)
  assert_eq(@clack.display_width("👩🏽‍💻"), 2)
  assert_eq(@clack.display_width("1️⃣"), 2)
  assert_eq(@clack.display_width("❤️"), 2)
  assert_eq(@clack.display_width("⚠️"), 2)
  assert_eq(@clack.display_width("\u{001b}[31mred\u{001b}[0m"), 3)
  assert_eq(@clack.display_width("👩\u{200d}💻"), 2)

  // Styler preserves outer SGR attributes cleanly and disables ANSI when color=false
  assert_eq(style_red("plain", false), "plain")
  assert_true(style_red("red", true).contains("\u{001b}[31m"))
  let bold_ver = style_bold("@pkg/a", true) + "@" + style_bold("1.0.0", true)
  let dimmed_ver = style_dim(bold_ver, true)
  assert_eq(@clack.strip_ansi(dimmed_ver), "@pkg/a@1.0.0")
  assert_true(dimmed_ver.contains("\u{001b}[22m\u{001b}[2m@"))
  let patch_line = style_gray(
    bold_ver +
    ", " +
    style_bold("@pkg/b", true) +
    "@" +
    style_bold("0.1.0", true),
    true,
  )
  assert_eq(@clack.strip_ansi(patch_line), "@pkg/a@1.0.0, @pkg/b@0.1.0")
  assert_true(patch_line.contains("\u{001b}[90m"))

  // NO_COLOR policy (https://no-color.org/) & TERM=dumb
  assert_true(
    should_enable_color(
      is_tty=true,
      no_color_flag=false,
      no_color_env=None,
      term_env=Some("xterm-256color"),
    ),
  )
  assert_true(
    should_enable_color(
      is_tty=true,
      no_color_flag=false,
      no_color_env=Some(""),
      term_env=None,
    ),
  )
  assert_true(
    !should_enable_color(
      is_tty=true,
      no_color_flag=false,
      no_color_env=Some("1"),
      term_env=None,
    ),
  )
  assert_true(
    !should_enable_color(
      is_tty=true,
      no_color_flag=true,
      no_color_env=None,
      term_env=None,
    ),
  )
  assert_true(
    !should_enable_color(
      is_tty=false,
      no_color_flag=false,
      no_color_env=None,
      term_env=None,
    ),
  )
  assert_true(
    !should_enable_color(
      is_tty=true,
      no_color_flag=false,
      no_color_env=None,
      term_env=Some("dumb"),
    ),
  )

  // has_no_color_flag ignores `--no-color` inside flag values or after `--`
  assert_true(has_no_color_flag(["status", "--no-color"]))
  assert_true(!has_no_color_flag(["add", "--summary", "--no-color"]))
  assert_true(!has_no_color_flag(["status", "--", "--no-color"]))

  // Longest-prefix unit change detection ignores `.changeset/` and avoids root false-positives
  let dummy_unit = (id : String, root : String) => @model.ReleaseUnit::{
    id,
    native_name: id,
    ecosystem: @model.MoonBit,
    workspace_id: "main",
    root,
    manifest: if root == "" {
      "moon.mod"
    } else {
      root + "/moon.mod"
    },
    version_path: if root == "" {
      "moon.mod"
    } else {
      root + "/moon.mod"
    },
    version_field: "version",
    version: Some("0.1.0"),
    version_span: None,
    visibility: @model.Public,
    publish: true,
    publish_config: None,
    dependencies: [],
  }
  let units = [
    dummy_unit("moonbit:acme/root", ""),
    dummy_unit("moonbit:acme/sub", "packages/sub"),
  ]
  assert_eq(
    compute_changed_flags(units, [
      ".changeset/note.md", "packages/sub/src/lib.mbt",
    ]),
    [false, true],
  )
  assert_eq(compute_changed_flags(units, ["src/main.mbt"]), [true, false])
}

///|
test "arguments parse release-notes flags without conflicting with global --version" {
  let rn = arguments([
    "release-notes", "--version", "0.1.0", "--file", "CHANGELOG.md", "--json",
  ])
  assert_eq(rn.command, "release-notes")
  assert_eq(rn.release_version, Some("0.1.0"))
  assert_eq(rn.file_path, Some("CHANGELOG.md"))
  assert_true(rn.json)
  assert_true(!rn.from_state)

  let rn_state = arguments(["release-notes", "--from-state", "--json"])
  assert_eq(rn_state.command, "release-notes")
  assert_true(rn_state.from_state)
  assert_true(rn_state.json)
  assert_true(
    wants_json_output(["release-notes", "--version", "0.1.0", "--json"]),
  )

  let pack_target = arguments([
    "pack", "--target", "linux-x64", "--manifest-out", "dist/pack.json", "--verify",
    "--artifacts-dir", "dist", "--json",
  ])
  assert_eq(pack_target.command, "pack")
  assert_eq(pack_target.pack_target, Some("linux-x64"))
  assert_eq(pack_target.manifest_out, Some("dist/pack.json"))
  assert_true(pack_target.verify_artifacts)
  assert_eq(pack_target.artifacts_dir, Some("dist"))

  let ver_md = arguments([
    "version", "--dry-run", "--output", "markdown", "--commit-metadata", "meta.json",
    "--no-format",
  ])
  assert_eq(ver_md.command, "version")
  assert_true(ver_md.dry_run)
  assert_true(ver_md.markdown)
  assert_true(ver_md.no_format)
  assert_eq(ver_md.commit_metadata_path, Some("meta.json"))

  let scoped_pub = arguments([
    "publish", "--registry", "npm=https://npm.pkg.github.com", "--registry", "cargo=private",
    "--tag", "npm=next", "--tag", "npm:@acme/ui=canary",
  ])
  assert_eq(
    scoped_pub.registry,
    Some("npm=https://npm.pkg.github.com,cargo=private"),
  )
  assert_eq(scoped_pub.dist_tag, Some("npm=next,npm:@acme/ui=canary"))
}

///|
test "v0.3.0 CLI argument parser: --flag=value, --major, tagless --snapshot, --otp, --reconcile, --help topic, --dry-run guard, int32 overflow" {
  let add_eq = arguments([
    "add", "--package=acme/a", "--major", "--summary=Breaking change", "--open",
  ])
  assert_eq(add_eq.command, "add")
  assert_eq(add_eq.packages, ["acme/a"])
  assert_eq(add_eq.bump, Some("major"))
  assert_eq(add_eq.summary, Some("Breaking change"))
  assert_true(add_eq.open_editor)

  let snap_tagless = arguments(["version", "--snapshot", "--ignore=acme/demo"])
  assert_eq(snap_tagless.command, "version")
  assert_true(snap_tagless.snapshot_enabled)
  assert_eq(snap_tagless.snapshot, None)
  assert_eq(snap_tagless.ignore_packages, ["acme/demo"])

  let snap_tagged = arguments(["version", "--snapshot=canary", "--dry-run"])
  assert_true(snap_tagged.snapshot_enabled)
  assert_eq(snap_tagged.snapshot, Some("canary"))
  assert_true(snap_tagged.dry_run)

  let pub_reconcile = arguments([
    "publish", "--otp=654321", "--reconcile", "--yes",
  ])
  assert_eq(pub_reconcile.otp, Some("654321"))
  assert_true(pub_reconcile.reconcile)

  let help_sub = arguments(["publish", "--help"])
  assert_eq(help_sub.command, "help")
  assert_eq(help_sub.help_topic, Some("publish"))
  assert_true(render_help(help_sub.help_topic).contains("--reconcile"))

  let help_before = arguments(["--help", "version"])
  assert_eq(help_before.command, "help")
  assert_eq(help_before.help_topic, Some("version"))

  // Reject `--dry-run` on unsupported subcommands
  let bad_dry = try {
    ignore(arguments(["add", "--dry-run"]))
    false
  } catch {
    @model.Invalid(d) => d.code == "usage"
    _ => false
  }
  assert_true(bad_dry)

  // Reject int32 overflow (2147483648)
  let bad_retry = try {
    ignore(arguments(["publish", "--retry", "2147483648"]))
    false
  } catch {
    @model.Invalid(d) => d.code == "usage"
    _ => false
  }
  assert_true(bad_retry)

  // Validate `--id` path traversal protection
  assert_eq(validate_changeset_id("feat-1.0_ok"), "feat-1.0_ok")
  for bad_id in ["../evil", "dir/file", "a\\b", ".hidden", "..", ""] {
    let rejected = try {
      ignore(validate_changeset_id(bad_id))
      false
    } catch {
      @model.Invalid(_) => true
      _ => false
    }
    assert_true(rejected)
  }

  // Changesets-compatible human-id (`adjective-noun-verb` lowercase kebab-case)
  let h1 = generate_human_id(1UL)
  let h2 = generate_human_id(2UL)
  let parts1 = h1.split("-").map(x => x.to_owned()).collect()
  assert_eq(parts1.length(), 3)
  assert_true(human_id_adjectives.contains(parts1[0]))
  assert_true(human_id_nouns.contains(parts1[1]))
  assert_true(human_id_verbs.contains(parts1[2]))
  assert_eq(validate_changeset_id(h1), h1)
  assert_true(h1 != h2)
  assert_true(next_human_id("sample", 0) != next_human_id("sample", 1))
}

///|
test "v0.3.0 CLI add message aliases, pre-1.0 major check, init config validation, and stderr diagnostics" {
  // `-m` / `--message` alias parsing
  let msg_add = arguments(["add", "-m", "short summary"])
  assert_eq(msg_add.command, "add")
  assert_eq(msg_add.summary, Some("short summary"))
  let msg_long = arguments(["add", "--message=long summary"])
  assert_eq(msg_long.summary, Some("long summary"))

  // Pre-1.0 major check
  assert_true(is_pre_one_zero_version("0.2.0"))
  assert_true(is_pre_one_zero_version("v0.0.1"))
  assert_true(!is_pre_one_zero_version("1.0.0"))

  // Interactive `init` generated config combinations validate cleanly against `config-v1.json`
  let cfg_github = build_init_config_json({
    use_github: true,
    github_repo: "test/test",
    auto_commit: true,
    access: "restricted",
    base_branch: "",
  })
  let parsed_gh = @engine.parse_config(cfg_github)
  assert_eq(parsed_gh.changelog.generator, "github")
  assert_eq(parsed_gh.github.repo, Some("test/test"))
  assert_eq(parsed_gh.commit.mode, @model.CommitMode::Both)
  assert_eq(parsed_gh.access, @model.Access::Restricted)
  assert_eq(parsed_gh.base_branch, "main")

  let cfg_builtin = build_init_config_json({
    use_github: false,
    github_repo: "",
    auto_commit: false,
    access: "public",
    base_branch: "develop",
  })
  let parsed_bi = @engine.parse_config(cfg_builtin)
  assert_eq(parsed_bi.changelog.generator, "builtin")
  assert_eq(parsed_bi.github.repo, None)
  assert_eq(parsed_bi.commit.mode, @model.CommitMode::Never)
  assert_eq(parsed_bi.access, @model.Access::Public)
  assert_eq(parsed_bi.base_branch, "develop")

  // Diagnostic stderr formatting: omit `:1:1:` when path is empty
  assert_eq(
    format_diagnostic_stderr(@model.diagnostic("usage", "missing tag")),
    "usage: missing tag",
  )
  assert_eq(
    format_diagnostic_stderr(
      @model.diagnostic(
        "invalid-json",
        "bad token",
        path="moon.mod",
        line=3,
        column=5,
      ),
    ),
    "moon.mod:3:5: invalid-json: bad token",
  )
}

///|
test "cac-backed CLI parsing edge cases: stdout dash, git-tag alias, no-format, shadowed release-notes --version, and error rejections" {
  let plan_stdout = arguments(["publish-plan", "--output", "-"])
  assert_eq(plan_stdout.command, "publish-plan")
  assert_eq(plan_stdout.output, "-")
  assert_true(plan_stdout.json)

  let gtag = arguments(["git-tag", "--dry-run", "--push"])
  assert_eq(gtag.command, "git-tag")
  assert_true(gtag.dry_run)
  assert_true(gtag.tag_push)

  let ver_fmt = arguments(["version", "--format", "json", "--no-format"])
  assert_eq(ver_fmt.command, "version")
  assert_true(ver_fmt.json)
  assert_true(ver_fmt.no_format)

  let rn_help = render_help(Some("release-notes"))
  assert_true(rn_help.contains("--version <ver>"))

  let pre_exit = arguments(["pre", "exit"])
  assert_eq(pre_exit.command, "pre")
  assert_eq(pre_exit.pre_action, Some("exit"))
  assert_eq(pre_exit.pre_tag, None)

  let pre_missing_msg = try {
    ignore(arguments(["pre"]))
    ""
  } catch {
    @model.Invalid(d) => d.message
    _ => ""
  }
  assert_true(
    pre_missing_msg.contains(
      "Missing required args for command `pre <enter|exit> [tag]`",
    ),
  )

  for
    bad_args in [
      ["nonexistent"],
      ["init", "--bogus"],
      ["pre"],
      ["pre", "status"],
      ["pre", "enter"],
      ["pre", "exit", "extra"],
      ["status", "--", "--no-color"],
    ] {
    let rejected = try {
      ignore(arguments(bad_args))
      false
    } catch {
      @model.Invalid(d) => d.code == "usage"
      _ => false
    }
    assert_true(rejected)
  }
}

///|
fn assert_editor_cmd(
  actual : EditorCommand?,
  expected_program : String,
  expected_args : Array[String],
  expected_mode : EditorMode,
) -> Unit raise {
  guard actual is Some(cmd) else {
    fail("expected Some(EditorCommand), got None")
  }
  assert_eq(cmd.program, expected_program)
  assert_eq(cmd.args, expected_args)
  assert_true(cmd.mode == expected_mode)
}

///|
test "editor command parsing, mode classification, and cross-platform running-editor detection" {
  // 1. Env var priority: MOONSET_EDITOR > LAUNCH_EDITOR > VISUAL > EDITOR
  let env1 = fn(k : String) -> String? {
    match k {
      "MOONSET_EDITOR" =>
        Some(
          "\"C:\\Program Files\\Microsoft VS Code\\Code.exe\" --reuse-window",
        )
      "LAUNCH_EDITOR" => Some("cursor")
      "VISUAL" => Some("zed")
      "EDITOR" => Some("nvim")
      _ => None
    }
  }
  assert_editor_cmd(
    parse_editor_env(env1),
    "C:\\Program Files\\Microsoft VS Code\\Code.exe",
    ["--reuse-window"],
    Gui,
  )

  let env2 = fn(k : String) -> String? {
    match k {
      "LAUNCH_EDITOR" => Some("code --wait")
      "EDITOR" => Some("vim")
      _ => None
    }
  }
  assert_editor_cmd(parse_editor_env(env2), "code", ["--wait"], Blocking)

  let env3 = fn(k : String) -> String? {
    match k {
      "EDITOR" => Some("nvim -u NONE")
      _ => None
    }
  }
  assert_editor_cmd(parse_editor_env(env3), "nvim", ["-u", "NONE"], Blocking)

  assert_true(classify_editor_mode("cursor", []) == Gui)
  assert_true(classify_editor_mode("cursor", ["-w"]) == Blocking)
  assert_true(classify_editor_mode("nano", []) == Blocking)
  assert_true(
    classify_editor_mode("/usr/bin/open", ["-a", "Visual Studio Code.app"]) ==
    Gui,
  )

  // 2. Integrated terminal host hints
  let cursor_hints = detect_terminal_host_hints(fn(k) {
    match k {
      "VSCODE_GIT_ASKPASS_NODE" =>
        Some("C:\\Users\\dev\\AppData\\Local\\Programs\\cursor\\Cursor.exe")
      "TERM_PROGRAM" => Some("vscode")
      _ => None
    }
  })
  assert_eq(cursor_hints[0], "cursor")

  let zed_hints = detect_terminal_host_hints(fn(k) {
    if k == "TERM_PROGRAM" {
      Some("zed")
    } else {
      None
    }
  })
  assert_eq(zed_hints, ["zed"])

  // 3. Windows running process matching (prefers host IDE hint & ignores updaters)
  let win_procs = [
    "C:\\Windows\\System32\\svchost.exe", "C:\\Users\\dev\\AppData\\Local\\Programs\\Microsoft VS Code\\tools\\inno_updater.exe",
    "C:\\Users\\dev\\AppData\\Local\\Programs\\Microsoft VS Code\\Code.exe", "C:\\Users\\dev\\AppData\\Local\\Programs\\cursor\\Cursor.exe",
  ]
  assert_editor_cmd(
    match_windows_running_editor(win_procs, []),
    "C:\\Users\\dev\\AppData\\Local\\Programs\\Microsoft VS Code\\Code.exe",
    [],
    Gui,
  )
  assert_editor_cmd(
    match_windows_running_editor(win_procs, ["cursor"]),
    "C:\\Users\\dev\\AppData\\Local\\Programs\\cursor\\Cursor.exe",
    [],
    Gui,
  )

  // 4. macOS running process matching
  let mac_procs = [
    "/Applications/Visual Studio Code.app/Contents/Frameworks/Code Helper.app/Contents/MacOS/Code Helper",
    "/Applications/Visual Studio Code.app/Contents/MacOS/Electron", "/Applications/Cursor.app/Contents/MacOS/Cursor",
    "/Applications/WebStorm.app/Contents/MacOS/webstorm",
  ]
  assert_editor_cmd(
    match_macos_running_editor(mac_procs, []),
    "/Applications/Visual Studio Code.app/Contents/Resources/app/bin/code",
    [],
    Gui,
  )
  assert_editor_cmd(
    match_macos_running_editor(mac_procs, ["cursor"]),
    "/Applications/Cursor.app/Contents/Resources/app/bin/cursor",
    [],
    Gui,
  )
  assert_editor_cmd(
    match_macos_running_editor(
      ["/Applications/WebStorm.app/Contents/MacOS/webstorm"],
      [],
    ),
    "/usr/bin/open",
    ["-a", "/Applications/WebStorm.app"],
    Gui,
  )

  // 5. Linux running process matching
  assert_editor_cmd(
    match_linux_running_editor(["bash", "zed-editor", "code"], ["zed"]),
    "zed",
    [],
    Gui,
  )

  // 6. Summary extraction strips '#' comment lines and normalizes CRLF
  assert_eq(
    extract_editor_summary(
      "# comment\r\nAdd external editor support\r\n\r\n- Auto-detect VS Code\r\n  # ignored indented comment\r\n",
    ),
    "Add external editor support\n\n- Auto-detect VS Code",
  )
  assert_eq(extract_editor_summary("\n# only comments\n  # still empty\n"), "")
}

///|
async test "interactive external editor flow supports GUI Continue/Cancel/Ctrl+C, blocking mode, and full add handoff" {
  // 1. GUI mode: launcher writes summary, user confirms Continue (Enter)
  let vt_ok = @clack.VirtualTerminal([b"\r"], tty=true)
  let s_ok = @clack.Session(
    term=vt_ok,
    color_level=None,
    with_guide=true,
    cancel_message="Canceled... 👋",
  )
  let mut observed_path = ""
  let res_ok = edit_summary_with_launcher(s_ok, "", Gui, async fn(path) {
    observed_path = path
    assert_true(path.has_suffix("changeset.md"))
    @fs.write_text(
      path, "Support editing changesets in VS Code\n\n# Please enter a summary\n",
    )
    true
  })
  assert_true(res_ok is EditorResult("Support editing changesets in VS Code"))
  assert_true(vt_ok.all_output().contains("Opening external editor..."))
  assert_true(vt_ok.all_output().contains("Continue"))
  assert_true(vt_ok.all_output().contains("Cancel"))
  // Temp directory is cleaned up after editing completes
  assert_true(!@fs.exists(observed_path))

  // 2. GUI mode: user picks Cancel ('n') -> EditorEmpty
  let vt_cancel_opt = @clack.VirtualTerminal([b"n"], tty=true)
  let s_cancel_opt = @clack.Session(
    term=vt_cancel_opt,
    color_level=None,
    with_guide=true,
    cancel_message="Canceled... 👋",
  )
  let res_cancel_opt = edit_summary_with_launcher(s_cancel_opt, "", Gui, async fn(
    path,
  ) {
    @fs.write_text(path, "Should be ignored on Cancel\n")
    true
  })
  assert_true(res_cancel_opt is EditorEmpty)

  // 3. GUI mode: user hits Ctrl+C -> EditorCancelled
  let vt_abort = @clack.VirtualTerminal([b"\x03"], tty=true)
  let s_abort = @clack.Session(
    term=vt_abort,
    color_level=None,
    with_guide=true,
    cancel_message="Canceled... 👋",
  )
  let res_abort = edit_summary_with_launcher(s_abort, "", Gui, _ => true)
  assert_true(res_abort is EditorCancelled)

  // 4. Blocking mode: reads directly without confirm prompt
  let vt_blk = @clack.VirtualTerminal([], tty=true)
  let s_blk = @clack.Session(
    term=vt_blk,
    color_level=None,
    with_guide=true,
    cancel_message="Canceled... 👋",
  )
  let res_blk = edit_summary_with_launcher(s_blk, "initial draft", Blocking, async fn(
    path,
  ) {
    let template = @fs.read_text(path)
    assert_true(template.contains("initial draft"))
    @fs.write_text(path, "Edited via vim\n# comment\n")
    true
  })
  assert_true(res_blk is EditorResult("Edited via vim"))
  assert_eq(vt_blk.all_output(), "")

  // 5. Launch failure -> EditorError
  let vt_err = @clack.VirtualTerminal([], tty=true)
  let s_err = @clack.Session(term=vt_err, color_level=None, with_guide=true)
  let res_err = edit_summary_with_launcher(s_err, "", Gui, _ => false)
  assert_true(res_err is EditorError)

  // 6. End-to-end interactive_add: single package -> Patch (Enter) -> empty summary (Enter) -> GUI confirm (Enter)
  let root = @fs.tmpdir(prefix="moonset-clack-add-editor-")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  @fs.mkdir(
    @path.Path(root).join(@path.Path(".changeset")).to_string(),
    recursive=true,
    allow_existing=true,
  )
  let unit = @model.ReleaseUnit::{
    id: "moonbit:acme/app",
    native_name: "acme/app",
    ecosystem: @model.MoonBit,
    workspace_id: "main",
    root: "",
    manifest: "moon.mod",
    version_path: "moon.mod",
    version_field: "version",
    version: Some("1.0.0"),
    version_span: None,
    visibility: @model.Public,
    publish: true,
    publish_config: None,
    dependencies: [],
  }
  let loaded = @workspace.LoadedWorkspace::{
    snapshot: @model.WorkspaceSnapshot::{
      root,
      workspaces: [],
      units: [unit],
      ownership: [],
      unmanaged: [],
      config: @model.Config::default(),
      sources: {},
      changed_files: [],
      warnings: [],
      git_head: None,
    },
    changesets: [],
    pre: None,
    changeset_directory: ".changeset",
    changeset_commits: {},
  }
  let opts = {
    ..arguments(["add", "--id", "editor-gui", "--no-format", "--no-commit"]),
    cwd: root,
    no_color: true,
  }
  // Enter (patch) -> Enter (empty summary -> open editor) -> Enter (Continue in GUI confirm)
  let vt_e2e = @clack.VirtualTerminal([b"\r", b"\r", b"\r"], tty=true)
  let s_e2e = @clack.Session(
    term=vt_e2e,
    color_level=None,
    with_guide=true,
    cancel_message="Canceled... 👋",
  )
  let code = interactive_add_with_session(opts, loaded, s_e2e, editor_runner=async fn(
    sess,
    draft,
  ) {
    edit_summary_with_launcher(sess, draft, Gui, async fn(path) {
      @fs.write_text(
        path, "Multi-line summary\n\n- Written in VS Code\n# comment\n",
      )
      true
    })
  })
  assert_eq(code, 0)
  let out = vt_e2e.all_output()
  assert_true(out.contains("(submit nothing to open an external editor)"))
  assert_true(out.contains("Opening external editor..."))
  let written = @fs.read_text(
    @path.Path(root).join(@path.Path(".changeset/editor-gui.md")).to_string(),
  )
  assert_true(written.contains("\"moonbit:acme/app\": patch"))
  assert_true(written.contains("Multi-line summary\n\n- Written in VS Code"))
}
