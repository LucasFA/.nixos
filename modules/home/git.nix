{
  self,
  config,
  pkgs,
  lib,
  ...
}:
let
  gitAliases = {
    ul = "!git add flake.lock && git commit -m 'update lockfile' && git push";
    sync = "!git pull --rebase && git push";
    # Like diff/show/log, with agenix secrets decrypted (see ageTextconv).
    # `!` aliases run at the top level; GIT_PREFIX restores the cwd.
    sdiff = "!f() { cd \"\${GIT_PREFIX:-.}\" && GIT_AGE_DECRYPT=1 git diff \"$@\"; }; f";
    sshow = "!f() { cd \"\${GIT_PREFIX:-.}\" && GIT_AGE_DECRYPT=1 git show \"$@\"; }; f";
    slog = "!f() { cd \"\${GIT_PREFIX:-.}\" && GIT_AGE_DECRYPT=1 git log \"$@\"; }; f";
    ovp = "!git commit --all -m 'Edited in local machine' && git push";
    ovs = "!git commit --all --allow-empty-message -m '' && git sync";
    lg = "lg1";
    lg1 = "lg1-specific --all -n 20";
    lg2 = "lg2-specific --all";
    lg3 = "lg3-specific --all";

    lg1-specific = "log --graph --abbrev-commit --decorate --format=format:'%C(bold blue)%h%C(reset) - %C(bold green)(%ar)%C(reset) %C(white)%s%C(reset) %C(dim white)- %an%C(reset)%C(auto)%d%C(reset)'";
    lg2-specific = "log --graph --abbrev-commit --decorate --format=format:'%C(bold blue)%h%C(reset) - %C(bold cyan)%aD%C(reset) %C(bold green)(%ar)%C(reset)%C(auto)%d%C(reset)%n''          %C(white)%s%C(reset) %C(dim white)- %an%C(reset)'";
    lg3-specific = "log --graph --abbrev-commit --decorate --format=format:'%C(bold blue)%h%C(reset) - %C(bold cyan)%aD%C(reset) %C(bold green)(%ar)%C(reset) %C(bold cyan)(committed: %cD)%C(reset) %C(auto)%d%C(reset)%n''          %C(white)%s%C(reset)%n''          %C(dim white)- %an <%ae> %C(reset) %C(dim white)(committer: %cn <%ce>)%C(reset)'";
  };
  # textconv for agenix secrets (diff=age in .gitattributes). By default
  # `git diff`, `git show` and `git log -p` show age-inspect's summary
  # (recipient types, post-quantum or not), so tools that run git (coding
  # agents, editors) never get plaintext. With GIT_AGE_DECRYPT=1 (the
  # sdiff/sshow/slog aliases) they show the plaintext when one of these keys
  # decrypts the file.
  # Don't set diff.age.cachetextconv: it would store plaintext in git notes.
  ageTextconv = pkgs.writeShellApplication {
    name = "git-age-textconv";
    runtimeInputs = [
      pkgs.age
      pkgs.coreutils
      pkgs.gnused
    ];
    text = ''
      ids=()
      if [ "''${GIT_AGE_DECRYPT-}" = 1 ]; then
        for key in "$HOME/.config/age/keys.txt" "$HOME/.ssh/id_ed25519"; do
          if [ -r "$key" ]; then ids+=(-i "$key"); fi
        done
      fi
      if [ ''${#ids[@]} -gt 0 ] && age -d "''${ids[@]}" -- "$1" 2>/dev/null; then
        exit 0
      fi
      # From stdin: the path is a temporary file whose name changes every run.
      age-inspect <"$1" | sed -e '/^Tip: /d' -e 's/^<stdin> is an/An/'
      # Changes on every re-encryption, so a changed secret always shows up as
      # a change, even when the summary is the same.
      read -r hash _ < <(sha256sum -- "$1")
      echo "Ciphertext SHA-256: $hash"
    '';
  };
  toBeIgnored = [
    ".nobackuplucasfa"
    ".direnv"
    ".claude"
  ];
in
{

  home.shellAliases = {
    g = "git";
    gs = "git status";
    gsw = "git switch";
    gsh = "git show";
    grs = "git restore";
    gd = "git diff";
    gds = "git diff --staged";
    gc = "git commit";
    gco = "git checkout";
    gp = "git push";
    gl = "git pull";
    ga = "git add";
    gaa = "git add --all";
    gapa = "git add --patch";
    gb = "git branch";
  };
  programs.diff-so-fancy = {
    enable = true;
    settings.stripLeadingSymbols = false;
    enableGitIntegration = true;
  };
  programs.gh = {
    enable = true;
    # Registers `gh auth git-credential` as git's credential helper for
    # https://github.com and https://gist.github.com (log in with `gh auth login`).
    gitCredentialHelper.enable = true;
    settings.git_protocol = "https";
  };
  programs.git = {
    enable = true;
    signing = {
      format = "ssh";
      signByDefault = false;
      key = null;
    };
    ignores = toBeIgnored;
    settings = {
      user = {
        name = "LucasFA";
        email = "23667494+LucasFA@users.noreply.github.com";
      };
      alias = gitAliases;
      safe.directory = "/home/lucasfa/.nixos";
      core = {
        autocrlf = "input";
        editor = "vim";
      };
      push.autoSetupRemote = "true";
      gpg.format = "ssh";
      commit = {
        verbose = true;
        # gpgSign = true;
      };
      color.ui = "true";
      init.defaultBranch = "main";

      diff = {
        algorithm = "histogram";
        colormoved = "default";
        colormovedws = "allow-indentation-change";
      };
      "diff \"age\"".textconv = lib.getExe ageTextconv;
      merge.conflictstyle = "zdiff3";
      rebase.missingCommitsCheck = "error";
      help.autocorrect = "prompt";
      branch.sort = "committerdate";
      # GitHub auth goes through `gh` (see programs.gh above) over HTTPS;
      # rewrite SSH-style remotes so existing clones keep working.
      "url \"https://github.com/\"" = {
        insteadOf = [
          "git@github.com:"
          "ssh://git@github.com/"
          "gh:"
        ];
      };

      "credential \"https://git.overleaf.com\"" = {
        helper = "store";
      };

      fetch.prune = "true";

      transfer.fsckobjects = "true";
      fetch.fsckobjects = "true";
      receive.fsckobjects = "true";
      "color \"diff-highlight\"" = {
        oldNormal = "red bold";
        oldHighlight = "red bold 52";
        newNormal = "green bold";
        newHighlight = "green bold 22";
      };
      "color \"diff\"" = {
        meta = "11";
        frag = "magenta bold";
        func = "146 bold";
        commit = "yellow bold";
        old = "red bold";
        new = "green bold";
        whitespace = "red reverse";
      };
    };
  };
}
