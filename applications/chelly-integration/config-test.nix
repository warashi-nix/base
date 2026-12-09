{ lib, runCommand }:
let
  stub =
    default:
    lib.mkOption {
      type = lib.types.anything;
      inherit default;
    };
  eval =
    module:
    (lib.evalModules {
      modules = [
        ../brainium
        ./default.nix
        {
          options.warashi = {
            claude = {
              enable = stub true;
              bundle = stub "claude-bundle";
              extraSettingsSources = stub [ ];
              extraSettings = stub "claude-extra-settings";
            };
            chelly = {
              workspaces = stub "/workspaces";
              claudeBundle = stub null;
              claudeExtraSettings = stub null;
              handoffRepos = stub { };
              handoffSessionRepo = stub null;
            };
            git.handoffWorkspaces = stub null;
            emacs.agentelHandoffDirectory = stub null;
          };
        }
        module
      ];
    }).config.warashi;

  tests = lib.runTests {
    test-hands-notes-and-claude-to-chelly = {
      expr =
        let
          w = eval {
            warashi.brainium.repository = "github.com/example/notes";
            warashi.claude.extraSettingsSources = [ { path = "/managed-settings.json"; } ];
          };
        in
        {
          inherit (w.chelly)
            claudeBundle
            claudeExtraSettings
            handoffRepos
            handoffSessionRepo
            ;
          git = w.git.handoffWorkspaces;
          emacs = w.emacs.agentelHandoffDirectory;
        };
      expected = {
        claudeBundle = "claude-bundle";
        claudeExtraSettings = "claude-extra-settings";
        handoffRepos."github.com/example/notes" = "brainium";
        handoffSessionRepo = "github.com/example/notes";
        git = "/workspaces";
        emacs = "/workspaces/github.com/example/notes/brainium/";
      };
    };
    # extraSettingsSources は秘密情報を含みうるので、無いときは activation で重ねる手順ごと入れない。
    test-omits-extra-settings-without-sources = {
      expr = (eval { }).chelly.claudeExtraSettings;
      expected = null;
    };
    test-gives-chelly-no-claude-config-when-claude-is-off = {
      expr = (eval { warashi.claude.enable = false; }).chelly.claudeBundle;
      expected = null;
    };
  };
in
assert lib.assertMsg (tests == [ ]) "chelly-integration tests failed: ${builtins.toJSON tests}";
runCommand "chelly-integration-config-test" { } ''
  touch "$out"
''
