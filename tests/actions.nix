# Steps in several parts, for ./actions.py: their state is files in $HOME.
{ pkgs, actions }:

let
  file = "~/secrets/box.yaml";
  environment.SOPS_AGE_KEY_FILE = "~/age.txt";
in
{
  api = {
    description = "Give this machine its API token.";
    check = ''[ -e "$HOME/deployed" ] || { echo "not deployed"; exit 1; }'';
    actions = [
      {
        title = "Create a token on the site";
        instructions = "On the site, Settings, New token.";
      }
      {
        title = "Region";
        ask = {
          name = "REGION";
          choices = [ "de" ];
          choicesFrom = "echo fr; echo us";
          default = "fr";
        };
      }
      {
        title = "Paste the token";
        ask = {
          name = "TOKEN";
          secret = true;
          validate = ''case $TOKEN in tok-*) ;; *) echo "A token starts with tok-."; exit 1 ;; esac'';
        };
      }
      (actions.sops {
        inherit file environment;
        key = [
          "api"
          "token"
        ];
        value = "TOKEN";
      })
      {
        title = "Only on other machines";
        when = "exit 1";
        run = ''touch "$HOME/wrong"'';
      }
      {
        title = "Deploy";
        run = ''
          [ "$TOKEN" = "tok-right \"quoted\"" ] || { echo "refused: wrong token"; exit 7; }
          echo "$REGION" > "$HOME/deployed"
        '';
      }
    ];
  };

  # Comes after api; an editor, and a file that is another machine's.
  edit = {
    description = "Edit the secrets by hand.";
    after = [ "api" ];
    check = ''[ -e "$HOME/noted" ] || { echo "no note"; exit 1; }'';
    actions = [
      (actions.sops {
        inherit file environment;
        key = [ "extra" ];
      })
      (actions.sops {
        file = "~/secrets/laptop.yaml";
        hosts = [ "laptop" ];
      })
      {
        title = "Note";
        ask = {
          name = "NOTE";
          default = "abc";
        };
      }
      (actions.write {
        file = "~/noted";
        value = "NOTE";
      })
    ];
  };

  # A key with a passphrase: checks neither ask for it nor wait; sops asks
  # when it changes the file. No check has a terminal.
  locked = {
    description = "Secrets behind a passphrase.";
    check = ''
      if (: < /dev/tty) 2> /dev/null; then echo "a check has a terminal"; exit 4; fi
      [ -e "$HOME/unlocked" ] || { echo "still locked"; exit 1; }
    '';
    actions =
      let
        locked = {
          file = "~/secrets/locked.yaml";
          environment.SOPS_AGE_KEY_FILE = "~/locked.age";
        };
      in
      [
        (actions.sops (locked // { key = [ "other" ]; }))
        {
          title = "New value";
          ask.name = "VALUE";
        }
        (actions.sops (
          locked
          // {
            key = [
              "deep"
              "new"
            ];
            value = "VALUE";
          }
        ))
        {
          title = "Unlock";
          when = "! (: < /dev/tty) 2> /dev/null";
          run = ''touch "$HOME/unlocked"'';
        }
      ];
  };

  fails = {
    description = "A plain run that fails the first time.";
    after = [ "edit" ];
    check = ''[ -e "$HOME/second" ] || { echo "not twice yet"; exit 1; }'';
    run = ''
      [ -e "$HOME/first" ] || { touch "$HOME/first"; exit 5; }
      touch "$HOME/second"
    '';
  };
}
