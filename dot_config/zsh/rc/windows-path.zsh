# WSL appends the whole Windows PATH (appendWindowsPath, on by default). Each of
# those /mnt/<drive> dirs is slow to scan, and zsh scans them all the first time
# anything looks a command up, which was ~70% of startup. Keep only the dirs
# whose commands are used from WSL: system tools (reg.exe, powershell.exe,
# clip.exe, explorer.exe; set-theme needs some of these), WindowsApps (winget,
# wt), WezTerm, VS Code, Zed and Rex. To use another Windows tool by name, add
# its dir here (lowercase, no trailing slash). Must run before the first command
# lookup below. No-op outside WSL, or where drives are not mounted under /mnt.
if [[ -n ${WSL_DISTRO_NAME:-} ]]; then
  () {
    local dir
    local -a kept
    for dir in "${path[@]}"; do
      case ${(L)dir%/} in
        /mnt/[a-z]/windows|\
        /mnt/[a-z]/windows/system32|\
        /mnt/[a-z]/windows/system32/windowspowershell/v1.0|\
        /mnt/[a-z]/program\ files/wezterm|\
        /mnt/[a-z]/program\ files/microsoft\ vs\ code/bin|\
        /mnt/[a-z]/users/*/appdata/local/microsoft/windowsapps|\
        /mnt/[a-z]/users/*/appdata/local/programs/microsoft\ vs\ code/bin|\
        /mnt/[a-z]/users/*/appdata/local/programs/zed/bin|\
        /mnt/[a-z]/users/*/appdata/local/superlogical/rex|\
        /mnt/[a-z]/users/*/appdata/local/superlogical/rex/bin) kept+=("$dir") ;;
        /mnt/[a-z]/*) ;;
        *) kept+=("$dir") ;;
      esac
    done
    path=("${kept[@]}")
  }
fi
