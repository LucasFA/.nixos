{
  self,
  config,
  pkgs,
  ...
}:
let
  gitAliases = {
    ul = "!git add flake.lock && git commit -m 'update lockfile' && git push";
    sync = "!git pull --rebase && git push";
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
  toBeIgnored = [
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
