# Where each step is defined, by name, for the checklist and --json: the
# files of its definitions, relative to the flake's source where they are in
# it. A plain function of the `my.finish-setup` option (system or
# home-manager), not a module.
{ lib }:
opt:
let
  # A file's path, relative to the flake's source where it is in it; ""
  # for a definition that is not in a file (an inline module).
  relative =
    file:
    let
      f = toString file;
      m = builtins.match "/nix/store/[^/]+/(.*)" f;
    in
    if m != null then
      lib.head m
    else if lib.hasPrefix "/" f then
      f
    else
      "";
  # A definition's attrsets, through mkIf/mkMerge/mkOverride wrappers (only
  # their names are read, so a false mkIf still names its file: harmless).
  attrsets =
    v:
    if !lib.isAttrs v then
      [ ]
    else if v._type or null == "merge" then
      lib.concatMap attrsets v.contents
    else if v ? _type && v ? content then
      attrsets v.content
    else if v ? _type then
      [ ]
    else
      [ v ];
in
lib.zipAttrsWith (_: files: lib.concatStringsSep ", " (lib.filter (f: f != "") (lib.unique files)))
  (
    lib.concatMap (
      d: map (lib.mapAttrs (_: _: relative d.file)) (attrsets d.value)
    ) opt.definitionsWithLocations
  )
