///|
fn cli_version() -> String {
  VERSION
}

///|
async fn stderr(message : String) -> Unit {
  @stdio.stderr.write(@utf8.encode(message + "\n"))
}

///|
/// Pure color-enable policy following https://no-color.org/ (`NO_COLOR` disables
/// color only when present and non-empty) and `TERM=dumb`.
fn should_enable_color(
  is_tty~ : Bool,
  no_color_flag~ : Bool,
  no_color_env~ : String?,
  term_env~ : String?,
) -> Bool {
  if no_color_flag {
    return false
  }
  @clack.detect_color_level(is_tty~, env_lookup=fn(name) {
    match name {
      "NO_COLOR" => no_color_env
      "TERM" => term_env
      _ => None
    }
  }) !=
  None
}

///|
fn terminal_color_enabled(no_color : Bool, stderr_stream : Bool) -> Bool {
  should_enable_color(
    is_tty=@clack.enable_ansi_output(stderr=stderr_stream),
    no_color_flag=no_color,
    no_color_env=@env.get_env_var("NO_COLOR"),
    term_env=@env.get_env_var("TERM"),
  )
}

///|
fn cli_styler(enabled : Bool) -> @clack.Styler {
  @clack.Styler(level=if enabled { Ansi16 } else { None })
}

///|
fn style_title(text : String, enabled : Bool) -> String {
  let s = cli_styler(enabled)
  s.bold(s.cyan(text))
}

///|
fn style_success(text : String, enabled : Bool) -> String {
  let s = cli_styler(enabled)
  s.bold(s.green(text))
}

///|
fn style_error(text : String, enabled : Bool) -> String {
  let s = cli_styler(enabled)
  s.bold(s.red(text))
}

///|
fn style_warn(text : String, enabled : Bool) -> String {
  let s = cli_styler(enabled)
  s.bold(s.yellow(text))
}

///|
fn style_warn_soft(text : String, enabled : Bool) -> String {
  cli_styler(enabled).yellow(text)
}

///|
fn style_pkg(text : String, enabled : Bool) -> String {
  let s = cli_styler(enabled)
  s.bold(s.blue(text))
}

///|
fn style_dim(text : String, enabled : Bool) -> String {
  cli_styler(enabled).dim(text)
}

///|
fn style_accent(text : String, enabled : Bool) -> String {
  cli_styler(enabled).cyan(text)
}

///|
fn style_kind(text : String, enabled : Bool) -> String {
  cli_styler(enabled).magenta(text)
}

///|
fn style_bump(bump : String, enabled : Bool) -> String {
  let s = cli_styler(enabled)
  match bump {
    "major" => s.bold(s.red(bump))
    "minor" => s.bold(s.green(bump))
    "patch" => s.bold(s.blue(bump))
    _ => bump
  }
}

///|
fn style_bold(text : String, enabled : Bool) -> String {
  cli_styler(enabled).bold(text)
}

///|
fn style_gray(text : String, enabled : Bool) -> String {
  cli_styler(enabled).gray(text)
}

///|
fn style_green(text : String, enabled : Bool) -> String {
  cli_styler(enabled).green(text)
}

///|
fn style_red(text : String, enabled : Bool) -> String {
  cli_styler(enabled).red(text)
}

///|
fn style_blue(text : String, enabled : Bool) -> String {
  cli_styler(enabled).blue(text)
}

///|
fn style_yellow(text : String, enabled : Bool) -> String {
  cli_styler(enabled).yellow(text)
}

///|
fn style_white(text : String, enabled : Bool) -> String {
  cli_styler(enabled).white(text)
}

///|
/// Render `@changesets/cli` colored `X.X.X` bump hints without surrounding parens
/// (suitable for `@clack.SelectOption(..., hint=...)`).
fn style_semver_hint_inner(kind : String, enabled : Bool) -> String {
  match kind {
    "major" => style_red("X", enabled) + ".X.X"
    "minor" => "X." + style_green("X", enabled) + ".X"
    "patch" => "X.X." + style_blue("X", enabled)
    _ => ""
  }
}

///|
/// Render `@changesets/cli` colored `(X.X.X)` bump hints (`(X.X.X)` with red/green/blue X).
fn style_semver_hint(kind : String, enabled : Bool) -> String {
  match kind {
    "major" =>
      style_gray("(", enabled) +
      style_red("X", enabled) +
      style_gray(".X.X)", enabled)
    "minor" =>
      style_gray("(X.", enabled) +
      style_green("X", enabled) +
      style_gray(".X)", enabled)
    "patch" =>
      style_gray("(X.X.", enabled) +
      style_blue("X", enabled) +
      style_gray(")", enabled)
    _ => ""
  }
}

///|
fn print_json(value : Json, pretty : Bool) -> Unit {
  println(
    if pretty {
      value.stringify(indent=2)
    } else {
      @model.canonical_json(value)
    },
  )
}

///|
fn resolve_cli_path(cwd : String, rel_or_abs : String) -> String {
  if @path.Path(rel_or_abs).is_absolute() {
    rel_or_abs
  } else if rel_or_abs == "" || rel_or_abs == "." {
    cwd
  } else {
    @path.Path(cwd).join(@path.Path(rel_or_abs)).to_string()
  }
}

///|
fn is_non_interactive() -> Bool {
  if @env.get_env_var("CI") is Some(v) && v != "" && v != "false" && v != "0" {
    return true
  }
  if @env.get_env_var("MOONSET_NON_INTERACTIVE") is Some(v) &&
    v != "" &&
    v != "false" &&
    v != "0" {
    return true
  }
  !@clack.Session().is_interactive()
}

///|
/// Validate changeset `--id` to prevent path traversal (`../`, `/`, `\`, hidden dotfiles).
fn validate_changeset_id(raw : String) -> String raise @model.MoonsetError {
  let trimmed = raw.trim().to_owned()
  if trimmed == "" ||
    trimmed == "." ||
    trimmed == ".." ||
    trimmed.has_prefix(".") {
    raise @model.Invalid(
      @model.diagnostic(
        "invalid-input",
        "Changeset --id must be a safe filename stem without leading dots or path separators: " +
        raw,
      ),
    )
  }
  for ch in trimmed.to_array() {
    let ok = (ch >= 'a' && ch <= 'z') ||
      (ch >= 'A' && ch <= 'Z') ||
      (ch >= '0' && ch <= '9') ||
      ch == '-' ||
      ch == '_' ||
      ch == '.'
    if !ok {
      raise @model.Invalid(
        @model.diagnostic(
          "invalid-input",
          "Changeset --id contains illegal character '" +
          ch.to_string() +
          "': " +
          raw,
        ),
      )
    }
  }
  trimmed
}
