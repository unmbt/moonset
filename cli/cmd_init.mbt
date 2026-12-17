///|
priv struct InitAnswers {
  use_github : Bool
  github_repo : String
  auto_commit : Bool
  access : String
  base_branch : String
}

///|
async fn detect_default_branch(cwd : String) -> String {
  let sym = @process.Cmd(
    "git",
    ["symbolic-ref", "--short", "refs/remotes/origin/HEAD"],
    cwd~,
  ).run(stdin=Empty, stdout=Collect, stderr=Collect) catch {
    _ => return "main"
  }
  if sym.exit_code == 0 {
    let raw = @utf8.decode_lossy(sym.stdout_binary()).trim().to_owned()
    if raw.has_prefix("origin/") && raw.length() > 7 {
      return raw[7:].to_owned()
    }
    if raw != "" {
      return raw
    }
  }
  let cur = @process.Cmd("git", ["branch", "--show-current"], cwd~).run(
    stdin=Empty,
    stdout=Collect,
    stderr=Collect,
  ) catch {
    _ => return "main"
  }
  if cur.exit_code == 0 {
    let branch = @utf8.decode_lossy(cur.stdout_binary()).trim().to_owned()
    if branch != "" {
      return branch
    }
  }
  "main"
}

///|
fn build_init_config_json(answers : InitAnswers) -> String {
  let base_branch = if answers.base_branch.trim() == "" {
    "main"
  } else {
    answers.base_branch.trim().to_owned()
  }
  let access = if answers.access == "public" { "public" } else { "restricted" }
  let changelog_block = if answers.use_github {
    let repo_json = Json::string(answers.github_repo.trim().to_owned()).stringify()
    "{\n    \"generator\": \"github\",\n    \"options\": {\n      \"repo\": " +
    repo_json +
    "\n    }\n  }"
  } else {
    "{\n    \"generator\": \"builtin\"\n  }"
  }
  let commit_mode = if answers.auto_commit { "both" } else { "never" }
  "{\n" +
  "  \"$schema\": \"https://moonset.dev/schema/config-v1.json\",\n" +
  "  \"schemaVersion\": 1,\n" +
  "  \"baseBranch\": " +
  Json::string(base_branch).stringify() +
  ",\n" +
  "  \"access\": " +
  Json::string(access).stringify() +
  ",\n" +
  "  \"changelog\": " +
  changelog_block +
  ",\n" +
  "  \"commit\": {\n" +
  "    \"mode\": \"" +
  commit_mode +
  "\"\n" +
  "  },\n" +
  "  \"formatter\": \"builtin\",\n" +
  "  \"ignore\": [],\n" +
  "  \"fixed\": [],\n" +
  "  \"linked\": [],\n" +
  "  \"updateInternalDependencies\": \"patch\"\n" +
  "}\n"
}

///|
async fn interactive_init(
  options : Options,
  config_path : String,
  dir : String,
) -> Int32 {
  let session = build_clack_session(options.no_color, with_guide=false)
  interactive_init_with_session(options, config_path, dir, session)
}

///|
async fn interactive_init_with_session(
  options : Options,
  config_path : String,
  dir : String,
  session : @clack.Session,
) -> Int32 {
  let color = session.styler.enabled()
  @clack.intro("🌙 moonset v" + cli_version(), session~)
  let state_ignore = resolve_cli_path(options.cwd, ".moonset/.gitignore")
  if @fs.exists(config_path) && !options.force {
    ignore(
      write_init_file(
        state_ignore,
        @executor.default_moonset_gitignore(),
        false,
      ),
    )
    @clack.log_success(
      style_green("Changesets", color) +
      " has already been initialized.\nChangeset commands can be run with no problems.",
      session~,
    )
    return 0
  }
  @clack.log_info(
    "A new " +
    style_blue("Changeset", color) +
    " configuration is being initialized...",
    session~,
  )

  let use_github = match
    @clack.confirm(
      "Should the GitHub integration be used for changelogs?",
      initial_value=false,
      session~,
    ) {
    Submitted(v) => v
    Cancelled | StepBack => {
      @clack.cancel(session~)
      return 130
    }
  }
  let github_repo = if use_github {
    match
      @clack.text(
        "What is the GitHub repository? (e.g. org/repo)",
        placeholder="org/repo",
        validate=fn(s) {
          if s.trim() == "" {
            Some("Can't be empty.")
          } else {
            None
          }
        },
        session~,
      ) {
      Submitted(repo) => repo
      Cancelled | StepBack => {
        @clack.cancel(session~)
        return 130
      }
    }
  } else {
    ""
  }
  let auto_commit = match
    @clack.confirm(
      "Should changeset files and version bumps be automatically committed?",
      initial_value=false,
      session~,
    ) {
    Submitted(v) => v
    Cancelled | StepBack => {
      @clack.cancel(session~)
      return 130
    }
  }
  let access = match
    @clack.select(
      "Should packages be published publicly or privately by default?",
      [
        @clack.SelectOption("restricted", "Private"),
        @clack.SelectOption("public", "Public"),
      ],
      session~,
    ) {
    Submitted(v) => v
    Cancelled | StepBack => {
      @clack.cancel(session~)
      return 130
    }
  }
  let detected_branch = detect_default_branch(options.cwd)
  let base_branch = match
    @clack.text(
      "Which base branch should be used?",
      placeholder=detected_branch,
      default_value=detected_branch,
      session~,
    ) {
    Submitted(branch) => branch
    Cancelled | StepBack => {
      @clack.cancel(session~)
      return 130
    }
  }

  let config_json = build_init_config_json({
    use_github,
    github_repo,
    auto_commit,
    access,
    base_branch,
  })
  ignore(write_init_file(config_path, config_json, options.force))
  let readme = @path.Path(dir).join(@path.Path("README.md")).to_string()
  ignore(write_init_file(readme, @executor.default_changeset_readme(), false))
  ignore(
    write_init_file(state_ignore, @executor.default_moonset_gitignore(), false),
  )

  let folder_rel = @path.Path(dir)
    .relative(base=@path.Path(options.cwd))
    .to_string()
    .replace_all(old="\\", new="/")
  let folder_label = if folder_rel == "" || folder_rel == "." {
    ".changeset"
  } else {
    folder_rel
  }
  let done_msg = [
    style_green("Changesets", color) + " initialization is complete.",
    "The " + style_blue(folder_label, color) + " folder has been updated with:",
    "- " +
    style_blue("config.json", color) +
    " (customized based on the provided preferences)",
    "- " +
    style_blue("README.md", color) +
    " (a quick guide for using changesets)",
  ].join("\n")
  @clack.log_success(done_msg, session~)
  0
}

///|
async fn write_init_file(path : String, content : String, force : Bool) -> Bool {
  if @fs.exists(path) && !force {
    return false
  }
  @fs.mkdir(
    @path.Path(path).dirname().to_string(),
    recursive=true,
    allow_existing=true,
  )
  @fs.write_text(path, content)
  true
}

///|
async fn init_command(options : Options) -> Int32 {
  let config_path = match options.config {
    Some(custom) => resolve_cli_path(options.cwd, custom)
    None => resolve_cli_path(options.cwd, ".changeset/config.json")
  }
  let dir = @path.Path(config_path).dirname().to_string()
  if !options.json && !options.yes && !options.quiet && !is_non_interactive() {
    return interactive_init(options, config_path, dir)
  }
  let detected_branch = detect_default_branch(options.cwd)
  let config = @executor.default_config_template().replace_all(
    old="\"baseBranch\": \"main\"",
    new="\"baseBranch\": " + Json::string(detected_branch).stringify(),
  )
  let created : Array[String] = []
  let skipped : Array[String] = []
  let conflicts : Array[String] = []
  let rel_config = @path.Path(config_path)
    .relative(base=@path.Path(options.cwd))
    .to_string()
    .replace_all(old="\\", new="/")
  if write_init_file(config_path, config, options.force) {
    created.push(rel_config)
  } else {
    skipped.push(rel_config)
  }
  let readme = @path.Path(dir).join(@path.Path("README.md")).to_string()
  let rel_readme = @path.Path(readme)
    .relative(base=@path.Path(options.cwd))
    .to_string()
    .replace_all(old="\\", new="/")
  if write_init_file(readme, @executor.default_changeset_readme(), false) {
    created.push(rel_readme)
  } else {
    skipped.push(rel_readme)
  }
  // Note: `.changeset/pre.json` is intentionally NOT gitignored (Changesets v3 / ADR-009).
  let state_ignore = resolve_cli_path(options.cwd, ".moonset/.gitignore")
  if write_init_file(state_ignore, @executor.default_moonset_gitignore(), false) {
    created.push(".moonset/.gitignore")
  } else {
    skipped.push(".moonset/.gitignore")
  }
  if options.json {
    print_json(
      {
        "schemaVersion": 1,
        "ok": true,
        "created": created,
        "skipped": skipped,
        "conflicts": conflicts,
        "config": config,
      },
      options.pretty,
    )
  } else if !options.quiet {
    let color = terminal_color_enabled(options.no_color, false)
    println(
      if created.is_empty() {
        style_warn("Changeset configuration already exists", color)
      } else {
        style_success("Initialized ", color) + style_pkg(dir, color)
      },
    )
  }
  0
}
