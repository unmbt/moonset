///|
async test "discover cargo workspace members and inherited versions" {
  let root = @fs.tmpdir(prefix="moonset-cargo-")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  @fs.mkdir(
    @path.Path(root).join(@path.Path(".changeset")).to_string(),
    recursive=true,
    allow_existing=true,
  )
  @fs.write_text(
    @path.Path(root).join(@path.Path(".changeset/config.json")).to_string(),
    "{\"experimental\":{\"mixedWorkspaces\":{\"mode\":\"coexist\",\"workspaces\":[{\"id\":\"rust\",\"ecosystem\":\"cargo\",\"root\":\".\",\"manager\":\"cargo\",\"includeRoot\":false}]}}}",
  )
  @fs.write_text(
    @path.Path(root).join(@path.Path("Cargo.toml")).to_string(),
    "[workspace]\nmembers = [\"crates/*\"]\n[workspace.package]\nversion = \"1.2.3\"\n",
  )
  for name in ["a", "b"] {
    let path = @path.Path(root).join(@path.Path("crates/" + name)).to_string()
    @fs.mkdir(path, recursive=true, allow_existing=true)
    @fs.write_text(
      @path.Path(path).join(@path.Path("Cargo.toml")).to_string(),
      if name == "a" {
        "[package]\nname = \"acme-a\"\nversion.workspace = true\n[dependencies]\nacme-b = { path = \"../b\", version = \"^1.2.3\" }\n[dev-dependencies]\nacme-b = { path = \"../b\", version = \"~1.2.3\", optional = true }\n[target.'cfg(unix)'.dependencies]\nacme-b = { path = \"../b\", version = \"^1.2.3\" }\n"
      } else {
        "[package]\nname = \"acme-b\"\nversion.workspace = true\n"
      },
    )
  }
  let loaded = @workspace.discover(root) catch {
    @model.Invalid(diagnostic) => {
      println(
        diagnostic.code + ": " + diagnostic.message + " @ " + diagnostic.path,
      )
      fail("discovery failed")
    }
    @model.Io(message) => fail(message)
    _ => fail("unexpected discovery error")
  }
  assert_eq(loaded.snapshot.units.length(), 2)
  assert_eq(loaded.snapshot.units[0].ecosystem, @model.Cargo)
  assert_eq(loaded.snapshot.units[0].version, Some("1.2.3"))
  assert_eq(loaded.snapshot.units[0].dependencies.length(), 3)
  assert_true(
    loaded.snapshot.units[0].dependencies.any(x => x.kind == @model.Optional),
  )
  assert_true(
    loaded.snapshot.units[0].dependencies.any(x => {
      x.target_condition == Some("cfg(unix)")
    }),
  )
  let plan = @engine.build_plan(loaded.snapshot, [
    {
      id: "cargo-release",
      releases: [{ unit_id: "cargo:acme-a", bump: @model.Patch, }],
      summary: "Cargo release",
      path: ".changeset/cargo.md",
      in_pre_dir: false,
    },
  ]) catch {
    @model.Invalid(diagnostic) => {
      println(
        diagnostic.code + ": " + diagnostic.message + " @ " + diagnostic.path,
      )
      fail("planning failed")
    }
    @model.Io(message) => fail(message)
  }
  assert_eq(plan.releases.length(), 2)
  let executable = @engine.build_version_plan(loaded.snapshot, plan, @model.VersionOptions::{
    dry_run: true,
    no_changelog: true,
    snapshot: false,
    snapshot_tag: None,
  }) catch {
    @model.Invalid(diagnostic) => {
      println(
        diagnostic.code + ": " + diagnostic.message + " @ " + diagnostic.path,
      )
      fail("version plan failed")
    }
    @model.Io(message) => fail(message)
  }
  assert_true(
    executable.edits.any(x => {
      x.path == "Cargo.toml" && x.after_text.contains("version = \"1.2.4\"")
    }),
  )
}

///|
async test "v0.3.0 Cargo TOML parser: multiline strings, publish.workspace, subtables, compound inline ranges, exclude, single-crate" {
  let root = @fs.tmpdir(prefix="moonset-cargo-toml-")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  @fs.mkdir(
    @path.Path(root).join(@path.Path(".changeset")).to_string(),
    recursive=true,
    allow_existing=true,
  )
  @fs.write_text(
    @path.Path(root).join(@path.Path(".changeset/config.json")).to_string(),
    "{\"experimental\":{\"mixedWorkspaces\":{\"mode\":\"coexist\",\"workspaces\":[{\"id\":\"rust\",\"ecosystem\":\"cargo\",\"root\":\".\",\"manager\":\"cargo\",\"includeRoot\":false}]}}}",
  )
  @fs.write_text(
    @path.Path(root).join(@path.Path("Cargo.toml")).to_string(),
    "[workspace]\nmembers = [\n  \"crates/*\", # comment\n]\nexclude = [\"crates/excluded\"]\n[workspace.package]\nversion = \"1.0.0\"\npublish = false\n",
  )
  for name in ["core", "app", "excluded"] {
    let dir = @path.Path(root).join(@path.Path("crates/" + name)).to_string()
    @fs.mkdir(dir, recursive=true, allow_existing=true)
    @fs.write_text(
      @path.Path(dir).join(@path.Path("Cargo.toml")).to_string(),
      if name == "core" {
        "[package]\nname = \"acme-core\"\ndescription = \"\"\"\nfake\nversion = \"9.9.9\"\n\"\"\"\nversion.workspace = true\npublish.workspace = true\n"
      } else if name == "app" {
        "[package]\nname = \"acme-app\"\nversion = \"0.5.0\"\n\n[dependencies.acme-core]\npath = \"../core\"\nversion = \">=1.0.0, <2.0.0\"\n\n[build-dependencies]\nacme-core = { version = \">=1.0.0, <2.0.0\", path = \"../core\" }\n"
      } else {
        "[package]\nname = \"acme-excluded\"\nversion = \"0.1.0\"\n"
      },
    )
  }
  let loaded = @workspace.discover(root, include_commits=false)
  assert_eq(loaded.snapshot.units.map(u => u.id), [
    "cargo:acme-app", "cargo:acme-core",
  ])
  let core = loaded.snapshot.units
    .iter()
    .find_first(u => u.id == "cargo:acme-core")
    .unwrap()
  assert_eq(core.version, Some("1.0.0"))
  assert_false(core.publish)
  let app = loaded.snapshot.units
    .iter()
    .find_first(u => u.id == "cargo:acme-app")
    .unwrap()
  assert_eq(app.dependencies.length(), 2)
  assert_eq(app.dependencies[0].requirement, ">=1.0.0, <2.0.0")
  assert_eq(app.dependencies[1].requirement, ">=1.0.0, <2.0.0")
  assert_eq(app.dependencies[1].kind, @model.Build)
  // Verify exact version_span points to real version, not multiline description fake version
  assert_true(app.version_span is Some(_))
  let span = app.version_span.unwrap()
  let app_src = loaded.snapshot.sources[app.manifest]
  assert_eq(
    @utf8.decode_lossy(@utf8.encode(app_src)[span.start:span.end]),
    "0.5.0",
  )

  // Single-crate Cargo repository without [workspace]
  let single = @fs.tmpdir(prefix="moonset-cargo-single-")
  defer (@fs.remove(single, recursive=true) catch { _ => () })
  @fs.mkdir(
    @path.Path(single).join(@path.Path(".changeset")).to_string(),
    recursive=true,
    allow_existing=true,
  )
  @fs.write_text(
    @path.Path(single).join(@path.Path(".changeset/config.json")).to_string(),
    "{\"experimental\":{\"mixedWorkspaces\":{\"mode\":\"coexist\",\"workspaces\":[{\"id\":\"rust\",\"ecosystem\":\"cargo\",\"root\":\".\",\"manager\":\"cargo\",\"includeRoot\":true}]}}}",
  )
  @fs.write_text(
    @path.Path(single).join(@path.Path("Cargo.toml")).to_string(),
    "[package]\nname = \"solo-crate\"\nversion = \"0.3.0\"\n",
  )
  let solo_loaded = @workspace.discover(single, include_commits=false)
  assert_eq(solo_loaded.snapshot.units.map(u => u.id), ["cargo:solo-crate"])
}

///|
async fn write_cargo_test_file(
  root : String,
  rel : String,
  content : String,
) -> Unit {
  let abs = @path.Path(root).join(@path.Path(rel)).to_string()
  @fs.mkdir(
    @path.Path(abs).dirname().to_string(),
    recursive=true,
    allow_existing=true,
  )
  @fs.write_text(abs, content)
}

///|
async test "discover cargo workspace implicit path-dependency members in mixed workspace" {
  let root = @fs.tmpdir(prefix="moonset-cargo-implicit-")
  defer (@fs.remove(root, recursive=true) catch { _ => () })
  write_cargo_test_file(
    root, "moon.mod", "name = \"acme/core\"\nversion = \"0.1.0\"\n",
  )
  write_cargo_test_file(
    root,
    ".changeset/config.json",
    (
      #|{
      #|  "schemaVersion": 1,
      #|  "experimental": {
      #|    "mixedWorkspaces": {
      #|      "mode": "unified",
      #|      "workspaces": [
      #|        { "id": "mbt", "ecosystem": "moonbit", "root": ".", "manager": "moon", "includeRoot": true },
      #|        { "id": "rust", "ecosystem": "cargo", "root": "rust", "manager": "cargo", "includeRoot": false }
      #|      ]
      #|    }
      #|  }
      #|}
    ),
  )
  write_cargo_test_file(
    root,
    "rust/Cargo.toml",
    (
      #|[workspace]
      #|members = ["crates/app"]
      #|exclude = ["crates/excluded"]
      #|
      #|[workspace.package]
      #|version = "0.2.0"
      #|
      #|[workspace.dependencies]
      #|acme-wsdep = { path = "crates/wsdep", version = "0.2.0" }
    ),
  )
  write_cargo_test_file(
    root,
    "rust/crates/app/Cargo.toml",
    (
      #|[package]
      #|name = "acme-app"
      #|version = "0.1.0"
      #|
      #|[dependencies]
      #|acme-direct = { path = "../direct", version = "^0.1.0" }
      #|acme-wsdep = { workspace = true }
      #|acme-excluded = { path = "../excluded/sub" }
      #|acme-nested-ws = { path = "../nested-ws" }
      #|acme-outside = { path = "../../../outside" }
    ),
  )
  write_cargo_test_file(
    root,
    "rust/crates/direct/Cargo.toml",
    (
      #|[package]
      #|name = "acme-direct"
      #|version = "0.1.0"
      #|
      #|[dev-dependencies]
      #|acme-leaf = { path = "../leaf" }
      #|
      #|[target.'cfg(unix)'.build-dependencies]
      #|acme-target = { path = "../target-dep", version = "0.1.0" }
    ),
  )
  write_cargo_test_file(
    root,
    "rust/crates/leaf/Cargo.toml",
    (
      #|[package]
      #|name = "acme-leaf"
      #|version = "0.1.0"
      #|
      #|[dev-dependencies]
      #|acme-direct = { path = "../direct" }
    ),
  )
  write_cargo_test_file(
    root, "rust/crates/target-dep/Cargo.toml", "[package]\nname = \"acme-target\"\nversion = \"0.1.0\"\n",
  )
  write_cargo_test_file(
    root, "rust/crates/wsdep/Cargo.toml", "[package]\nname = \"acme-wsdep\"\nversion.workspace = true\n",
  )
  // Must NOT be discovered: nested under `exclude`, separate `[workspace]`, or outside Cargo workspace root
  write_cargo_test_file(
    root, "rust/crates/excluded/sub/Cargo.toml", "[package]\nname = \"acme-excluded\"\nversion = \"0.1.0\"\n",
  )
  write_cargo_test_file(
    root, "rust/crates/nested-ws/Cargo.toml", "[workspace]\n[package]\nname = \"acme-nested-ws\"\nversion = \"0.1.0\"\n",
  )
  write_cargo_test_file(
    root, "outside/Cargo.toml", "[package]\nname = \"acme-outside\"\nversion = \"0.1.0\"\n",
  )
  write_cargo_test_file(
    root, ".changeset/implicit-cargo.md", "---\n\"cargo:acme-direct\": minor\n\"cargo:acme-leaf\": patch\n\"cargo:acme-wsdep\": patch\n---\n\nRelease implicit Cargo workspace members.\n",
  )

  let loaded = @workspace.discover(root, include_commits=false)
  assert_eq(loaded.snapshot.units.map(u => u.id), [
    "cargo:acme-app", "cargo:acme-leaf", "cargo:acme-wsdep", "cargo:acme-direct",
    "cargo:acme-target", "moonbit:acme/core",
  ])

  let plan = @engine.build_plan(loaded.snapshot, loaded.changesets)
  assert_eq(plan.releases.map(r => r.unit_id), [
    "cargo:acme-app", "cargo:acme-leaf", "cargo:acme-wsdep", "cargo:acme-direct",
  ])
  let direct_rel = plan.releases
    .iter()
    .find_first(r => r.unit_id == "cargo:acme-direct")
    .unwrap()
  assert_eq(direct_rel.new_version, "0.2.0")
  let leaf_rel = plan.releases
    .iter()
    .find_first(r => r.unit_id == "cargo:acme-leaf")
    .unwrap()
  assert_eq(leaf_rel.new_version, "0.1.1")
  let wsdep_rel = plan.releases
    .iter()
    .find_first(r => r.unit_id == "cargo:acme-wsdep")
    .unwrap()
  assert_eq(wsdep_rel.new_version, "0.2.1")

  let version_plan = @engine.build_version_plan(loaded.snapshot, plan, @model.VersionOptions::{
    dry_run: true,
    no_changelog: true,
    snapshot: false,
    snapshot_tag: None,
  })
  assert_true(
    version_plan.edits.any(e => {
      e.path == "rust/crates/direct/Cargo.toml" &&
      e.after_text.contains("version = \"0.2.0\"")
    }),
  )
  assert_true(
    version_plan.edits.any(e => {
      e.path == "rust/crates/app/Cargo.toml" &&
      e.after_text.contains("version = \"^0.2.0\"")
    }),
  )
  assert_true(
    version_plan.edits.any(e => {
      e.path == "rust/Cargo.toml" &&
      e.after_text.contains("version = \"0.2.1\"")
    }),
  )

  // File changes inside an implicitly discovered Cargo crate must be recognized as relevant
  let snapshot_with_changes : @model.WorkspaceSnapshot = {
    ..loaded.snapshot,
    changed_files: ["rust/crates/direct/src/lib.rs"],
  }
  assert_eq(@engine.relevant_changes(snapshot_with_changes), [
    "rust/crates/direct/src/lib.rs",
  ])
}

///|
async test "discover cargo root package with empty [workspace] and single-crate isolation" {
  // 1. Root [package] + empty [workspace] with includeRoot = true
  let with_root = @fs.tmpdir(prefix="moonset-cargo-root-ws-")
  defer (@fs.remove(with_root, recursive=true) catch { _ => () })
  write_cargo_test_file(
    with_root, ".changeset/config.json", "{\"experimental\":{\"mixedWorkspaces\":{\"mode\":\"coexist\",\"workspaces\":[{\"id\":\"rust\",\"ecosystem\":\"cargo\",\"root\":\".\",\"manager\":\"cargo\",\"includeRoot\":true}]}}}",
  )
  write_cargo_test_file(
    with_root, "Cargo.toml", "[package]\nname = \"acme-root\"\nversion = \"0.1.0\"\n\n[dependencies]\nacme-helper = { path = \"crates/helper\", version = \"0.1.0\" }\n\n[workspace]\n",
  )
  write_cargo_test_file(
    with_root, "crates/helper/Cargo.toml", "[package]\nname = \"acme-helper\"\nversion = \"0.1.0\"\n",
  )
  let loaded_with_root = @workspace.discover(with_root, include_commits=false)
  assert_eq(loaded_with_root.snapshot.units.map(u => u.id), [
    "cargo:acme-root", "cargo:acme-helper",
  ])

  // 2. Root [package] + empty [workspace] with includeRoot = false still discovers implicit path deps
  write_cargo_test_file(
    with_root, ".changeset/config.json", "{\"experimental\":{\"mixedWorkspaces\":{\"mode\":\"coexist\",\"workspaces\":[{\"id\":\"rust\",\"ecosystem\":\"cargo\",\"root\":\".\",\"manager\":\"cargo\",\"includeRoot\":false}]}}}",
  )
  let loaded_without_root = @workspace.discover(
    with_root,
    include_commits=false,
  )
  assert_eq(loaded_without_root.snapshot.units.map(u => u.id), [
    "cargo:acme-helper",
  ])

  // 3. Single-crate Cargo root WITHOUT [workspace] does NOT implicitly include path deps
  let single = @fs.tmpdir(prefix="moonset-cargo-non-ws-")
  defer (@fs.remove(single, recursive=true) catch { _ => () })
  write_cargo_test_file(
    single, ".changeset/config.json", "{\"experimental\":{\"mixedWorkspaces\":{\"mode\":\"coexist\",\"workspaces\":[{\"id\":\"rust\",\"ecosystem\":\"cargo\",\"root\":\".\",\"manager\":\"cargo\",\"includeRoot\":true}]}}}",
  )
  write_cargo_test_file(
    single, "Cargo.toml", "[package]\nname = \"solo-root\"\nversion = \"0.1.0\"\n\n[dependencies]\nlocal-dep = { path = \"crates/local-dep\", version = \"0.1.0\" }\n",
  )
  write_cargo_test_file(
    single, "crates/local-dep/Cargo.toml", "[package]\nname = \"local-dep\"\nversion = \"0.1.0\"\n",
  )
  let loaded_single = @workspace.discover(single, include_commits=false)
  assert_eq(loaded_single.snapshot.units.map(u => u.id), ["cargo:solo-root"])
}
