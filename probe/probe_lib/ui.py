"""Talking to the person at the machine: one question at a time, Enter takes the safe answer shown in brackets,
a wrong key is asked again (never fatal). Input ends (EOF) raise Quit; Ctrl+C raises KeyboardInterrupt to the
caller, which returns to the menu or ends cleanly."""

import getpass
import sys


class Quit(Exception):
    """No more input (the window's input closed): end cleanly."""


def say(text=""):
    print(text, flush=True)


def _read(prompt, hidden=False):
    try:
        if hidden and sys.stdin.isatty():
            return getpass.getpass(prompt)
        ans = input(prompt)
        if not sys.stdin.isatty():
            print(flush=True)   # input from a file or pipe: end the prompt's line (the answer is not echoed)
        return ans
    except EOFError:
        raise Quit()


def choose(question, options, default, read=None):
    """options: list of (key, label). Returns the chosen key; Enter = default."""
    read = read or _read
    keys = [k for k, _ in options]
    while True:
        say(question)
        for k, label in options:
            say("  %s  %s%s" % (k, label, "   <- recommended" if k == default else ""))
        ans = read("Your choice [%s]: " % (default or "Enter")).strip().lower()
        if ans == "":
            return default
        if ans in keys:
            return ans
        shown = "'%s'" % ans if len(ans) <= 20 and "://" not in ans else "That answer"
        say("%s is not one of the choices (%s). Please type one of them, or just press Enter for %s." %
            (shown, ", ".join(k for k in keys if k), default or "the first one"))


def yes_no(question, default_yes, read=None):
    """Returns True/False; Enter = the default (shown in capitals)."""
    read = read or _read
    hint = "Y/n" if default_yes else "y/N"
    while True:
        ans = read("%s [%s]: " % (question, hint)).strip().lower()
        if ans == "":
            return default_yes
        if ans in ("y", "yes"):
            return True
        if ans in ("n", "no"):
            return False
        say("Please type y or n (or just press Enter for %s)." % ("yes" if default_yes else "no"))


def text(prompt, hidden=False, read=None):
    read = read or (lambda p: _read(p, hidden))
    return read(prompt).strip()


def pause(prompt="Press Enter to continue. ", read=None):
    (read or _read)(prompt)
