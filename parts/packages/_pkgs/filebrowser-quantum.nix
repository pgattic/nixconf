{
  lib,
  fetchFromGitHub,
  applyPatches,
  buildGo127Module,
  buildNpmPackage,
  nix-update-script,
}:

let
  version = "2.2.1-beta";

  src = applyPatches {
    name = "source"; # sourceRoot below is relative to it
    src = fetchFromGitHub {
      owner = "gtsteffaniak";
      repo = "filebrowser";
      tag = "v${version}";
      hash = "sha256-tbyPrUHFDvI0n+M4fxJyitlr2negfuvNJ1ZMNn917BU=";
    };
    patches = [
      # Open Collabora in dark mode when FileBrowser is dark; not upstream yet
      ./patches/filebrowser-collabora-dark-theme.patch
      # No previous/next file arrows over the office editors; not upstream yet
      ./patches/filebrowser-no-nav-in-office-editors.patch
      # Option to open office files in the viewer first (Edit opens the editor); not upstream
      # yet. Made on top of the two patches above (they touch the same lines).
      ./patches/filebrowser-office-viewer-first.patch
      # Vim keybinding: :w saves, and the vim mode is shown in the status bar; not upstream yet
      ./patches/filebrowser-vim-write.patch
    ];
  };

  frontend = buildNpmPackage {
    pname = "filebrowser-quantum-frontend";
    inherit version src;

    sourceRoot = "${src.name}/frontend";
    npmDepsHash = "sha256-PrfjO++xbw80lBd/vo+DQRZhX9j1sMt0nTEpqa1KSUk=";

    # plyr 3.8.5's preinstall runs `npx only-allow pnpm`, which needs the network. The only other
    # install script (esbuild) just double-checks its prebuilt binary, so skip them all.
    npmRebuildFlags = [ "--ignore-scripts" ];

    buildPhase = ''
      runHook preBuild

      npm run build:docker -- --outDir dist

      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall

      mkdir -p $out
      cp -r dist/* $out

      runHook postInstall
    '';
  };

in
buildGo127Module {
  pname = "filebrowser-quantum";
  inherit version src;

  sourceRoot = "${src.name}/backend";

  excludedPackages = [ "/scripts/" ];

  vendorHash = "sha256-gUEcoVryW9tIHyYz2D83Bai5qB8RxlfaEvREN4yMM9U=";

  # Tests open database fixtures in _docker for writing
  postUnpack = ''
    chmod -R u+w ${src.name}/_docker
  '';

  preBuild = ''
    # 2.2 moved the embedded frontend from internal/web/embed to internal/web/dist
    cp -r ${frontend}/* internal/web/dist/
  '';

  # PreservesFilePermissions creates a setuid/setgid file, which the Nix build sandbox doesn't
  # allow; NoTimingAttack measures response times and fails when the builder is busy.
  checkFlags = [ "-skip=^(TestResourcePutHandler_PreservesFilePermissions|TestJSONAuth_NoTimingAttack)$" ];

  # goModules inherits preBuild, which would make it depend on the frontend;
  # nix-update then records the npmDepsHash mismatch as vendorHash
  overrideModAttrs = {
    preBuild = "";
  };

  postInstall = ''
    mv $out/bin/backend $out/bin/filebrowser-quantum
  '';

  ldflags = [
    "-w"
    "-s"
    "-X github.com/gtsteffaniak/filebrowser/backend/internal/version.CommitSHA=testingCommit"
    "-X github.com/gtsteffaniak/filebrowser/backend/internal/version.Version=testing"
  ];

  passthru = {
    inherit frontend;
    updateScript = nix-update-script {
      extraArgs = [
        "--subpackage"
        "frontend"
      ];
    };
  };

  meta = {
    description = "Access and manage your files from the web";
    homepage = "https://github.com/gtsteffaniak/filebrowser";
    changelog = "https://github.com/gtsteffaniak/filebrowser/blob/v${version}/CHANGELOG.md";
    license = lib.licenses.asl20;
    maintainers = with lib.maintainers; [
      jocimsus
      denperidge
    ];
    mainProgram = "filebrowser-quantum";
  };
}
