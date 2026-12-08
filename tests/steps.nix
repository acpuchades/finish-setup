# The steps both tests use: their state is files under $FINISH_SETUP_TEST.
{
  done-step = {
    description = "A step whose check passes.";
    check = "exit 0";
    run = "exit 0";
  };
  needed-a = {
    description = "Make flag a.";
    details = "Some details about a.";
    check = ''[ -e "$FINISH_SETUP_TEST/a" ] || { echo "flag a missing"; exit 1; }'';
    run = ''touch "$FINISH_SETUP_TEST/a"'';
  };
  needed-b = {
    description = "Make flag b.";
    check = ''[ -e "$FINISH_SETUP_TEST/b" ] || { echo "flag b missing"; exit 1; }'';
    run = ''touch "$FINISH_SETUP_TEST/b"'';
  };
  needed-c = {
    description = "Make flag c, after flag a.";
    after = [ "needed-a" ];
    check = ''[ -e "$FINISH_SETUP_TEST/c" ] || { echo "flag c missing"; exit 1; }'';
    run = ''touch "$FINISH_SETUP_TEST/c"'';
  };
  broken-step = {
    description = "A step whose check fails.";
    check = "echo boom >&2; exit 4";
    run = "exit 0";
  };
}
