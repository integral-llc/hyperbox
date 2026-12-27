# Local macOS builds of Hyperbox for this Mac: no self-updater, no usage data. Its QML tests: test-ui.
# Needs Rust, `brew install just icu4c` and Qt from Qt's own builds in ~/Qt (docs/release.md, "On a
# Mac by hand"; Homebrew's Qt crashes QML).

export QMAKE := env('QMAKE', home_directory() / 'Qt/6.12.0/macos/bin/qmake')
export HYPERBOX_VERSION := env('HYPERBOX_VERSION', '0.0.0-dev')
export HYPERBOX_PROFILE := 'release'
export MACOSX_DEPLOYMENT_TARGET := '15.0'
# .cargo/config.toml asks for sccache; one checkout on one Mac does not need it.
export CARGO_BUILD_RUSTC_WRAPPER := env('CARGO_BUILD_RUSTC_WRAPPER', '')

# "-" is an ad hoc signature.
sign_identity := env('HYPERBOX_SIGN_IDENTITY', '-')
binary := justfile_directory() / 'target/release/hyperbox'
staged := justfile_directory() / 'target/deploy/Hyperbox.app'
installed := '/Applications/Hyperbox.app'
pack_dir := env('HYPERBOX_PACK_DIR', home_directory() / 'tmp')

_default:
    @just --list

# Build the release binary without the updater
build:
    @test -x "$QMAKE" || { echo "Qt not found at $QMAKE (docs/release.md, On a Mac by hand)" >&2; exit 1; }
    cargo build --release --locked -p hyperbox --bin hyperbox --no-default-features

# Make the signed, self-contained app in target/deploy
bundle: build
    #!/usr/bin/env bash
    set -euo pipefail
    app='{{ staged }}'
    mkdir -p "$(dirname "$app")"
    python3 packaging/macos/bundle.py '{{ binary }}' "$app" --version "$HYPERBOX_VERSION"

    # The app has no build switch for usage data; it reads this one at each start.
    plist="$app/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c 'Add :LSEnvironment dict' \
      -c 'Add :LSEnvironment:HYPERBOX_NO_ANALYTICS string 1' "$plist"

    # macdeployqt reports missing database drivers and still succeeds; those plugins go below.
    log="$(dirname "$app")/macdeployqt.log"
    "$(dirname "$QMAKE")/macdeployqt" "$app" -qmldir=crates/app/qml -qmldir=crates/ui/qml >"$log" 2>&1 \
      || { cat "$log" >&2; exit 1; }
    rm -rf "$app/Contents/PlugIns/"{position,canbus,sqldrivers}

    # Qt's libraries hold both architectures.
    arch=$(uname -m)
    find "$app" -type f \( -perm -u+x -o -name '*.dylib' \) | while read -r file; do
      if [ "$(lipo -archs "$file" 2>/dev/null | wc -w)" -gt 1 ]; then
        lipo -thin "$arch" "$file" -output "$file.thin" && mv -f "$file.thin" "$file"
      fi
    done
    codesign --force --deep --sign '{{ sign_identity }}' "$app" 2>/dev/null
    codesign --verify --deep --strict "$app"

    outside=$(find "$app" -type f \( -perm -u+x -o -name '*.dylib' \) -exec otool -L {} + 2>/dev/null \
      | grep -E '^[[:space:]]+(/opt/homebrew|/usr/local|/Users)' | sort -u || true)
    [ -z "$outside" ] || { echo "libraries outside the app:" >&2; echo "$outside" >&2; exit 1; }
    echo "bundled $app"

_not-running:
    @! pgrep -f '^{{ installed }}/Contents/MacOS/hyperbox' >/dev/null || { echo "Quit Hyperbox, then deploy again." >&2; exit 1; }

# Build Hyperbox and install it in /Applications
deploy: _not-running bundle
    #!/usr/bin/env bash
    set -euo pipefail
    just _not-running
    app='{{ installed }}'
    new="$app.new"
    old="$app.old"
    rm -rf "$new" "$old"
    ditto '{{ staged }}' "$new"
    codesign --verify --deep --strict "$new"
    # The old app goes only once the new one is in its place.
    [ ! -e "$app" ] || mv "$app" "$old"
    mv "$new" "$app" || { [ ! -e "$old" ] || mv "$old" "$app"; exit 1; }
    rm -rf "$old"

    # The usage data switch starts off too, for a start that does not go through the bundle.
    home="$HOME/.hyperbox"
    [ -d "$home" ] || mkdir -m 700 "$home"
    [ -e "$home/analytics.json" ] || echo '{"enabled":false}' > "$home/analytics.json"
    echo "installed $app"

# Run the QML tests in Docker, with no window on the screen: all, some (tst_Reader ...) or --changed
test-ui *tests='--all':
    #!/usr/bin/env bash
    set -euo pipefail
    docker info >/dev/null 2>&1 || { echo "Start Docker, then run just test-ui again." >&2; exit 1; }
    docker build -q -t hyperbox-ui-tests packaging/ui-tests >/dev/null
    # The tests read a copy: a folder of the Mac ignores case in Docker, and the scan for other mail
    # apps then finds org.mozilla.Thunderbird twice. The memory limit ends a run that needs too much
    # before it takes from other containers; the job counts fit in it. The volume keeps the copy,
    # the crates and target/ for the next run.
    docker run --rm --init --memory=3500m --cpus=8 \
      -v '{{ justfile_directory() }}:/checkout:ro' -v hyperbox-ui-tests:/cache \
      -e CARGO_BUILD_JOBS=3 -e HYPERBOX_QML_JOBS=5 hyperbox-ui-tests bash -euc '
        rsync -a --delete --exclude=/target --exclude=/.claude --exclude=/.env /checkout/ src/
        cd src
        python3 tools/hb.py build capture
        # remote_content draws mail in the same tool, so it needs this display too.
        [ "$*" != --all ] || cargo build --locked -q -p hyperbox --test remote_content
        status=0
        xvfb-run -a -s "-screen 0 1920x1200x24" python3 tools/hb.py qmltest "$@" --retry || status=1
        [ "$*" != --all ] || xvfb-run -a dbus-run-session --config-file=tools/dbus/session.conf -- \
          cargo test --locked -q -p hyperbox --test remote_content || status=1
        exit $status' test-ui {{ tests }}

# Make one zip of the installed app and the profile (mail, settings, passwords) for another Mac
pack: _not-running
    #!/usr/bin/env bash
    set -euo pipefail
    umask 077
    app='{{ installed }}'
    profile="$HOME/.hyperbox"
    zip="{{ pack_dir }}/Hyperbox-pack.zip"
    [ -d "$app" ] || { echo "Hyperbox is not installed: run just deploy" >&2; exit 1; }
    [ -d "$profile" ] || { echo "no profile at $profile" >&2; exit 1; }
    work=$(mktemp -d)
    trap 'rm -rf "$work"' EXIT
    pack="$work/Hyperbox-pack"
    mkdir -p "$pack" "$(dirname "$zip")"
    ditto "$app" "$pack/Hyperbox.app"
    # Sockets and locks belong to a running app; tar leaves sockets out.
    mkdir "$pack/profile"
    tar -C "$profile" --exclude '*.lock' --exclude '*.sock' -cf - . | tar -C "$pack/profile" -xpf -
    cp packaging/macos/install-pack.sh "$pack/install.sh"
    uname -m > "$pack/arch"
    ditto -c -k --keepParent "$pack" "$zip.new"
    mv -f "$zip.new" "$zip"
    echo "packed $zip ($(du -h "$zip" | cut -f1)). It holds your passwords: delete it after the move."
    echo "On the other Mac: unzip it, then run: bash Hyperbox-pack/install.sh"
