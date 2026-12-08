"""What every test stage shares: the evidence file, Ctrl+C and errors, the summary rewritten at the end."""

from . import ui
from .evidence import Evidence


class StageRun:
    """with StageRun(ctx, 'smoke') as st: ... ; st.ev is the evidence. On leaving: finalize(st) is called (it sets the
    Status from what was found), the file is saved, the summary rewritten. Ctrl+C is passed on to the caller after
    the evidence is written; any other error is recorded and shown as one line (no traceback on screen)."""

    def __init__(self, ctx, stage, finalize):
        self.ctx, self.stage, self.finalize = ctx, stage, finalize
        self.ev = Evidence(ctx.evdir, stage, ctx.evname(stage), ctx.name, echo=ui.say)
        self.completed = False
        self.why = "interrupted: Ctrl+C or window closed"

    def __enter__(self):
        return self

    def __exit__(self, et, exc, tb):
        if et is None:
            self.completed = True
        elif issubclass(et, KeyboardInterrupt):
            self.why = "interrupted: Ctrl+C or window closed"
            self.ev.say("")
            self.ev.say("STOPPED by Ctrl+C: the results so far are kept.")
        else:
            self.why = "run aborted by an error, see Errors"
            self.ev.error(exc, "stage %s" % self.stage)
            self.ev.say("ERROR: %s (details in the evidence file)" % (str(exc) or exc.__class__.__name__))
        try:
            self.finalize(self)
        except Exception as e:
            self.ev.error(e, "finalize")
            self.ev.status = "INCOMPLETE (%s)" % self.why
        self.ev.save()
        from . import summary
        summary.write_safe(self.ctx)
        ui.say("")
        ui.say("Status: %s" % self.ev.status)
        ui.say("Evidence file: %s" % self.ev.path)
        # Ctrl+C goes on to the menu; other errors end here (recorded)
        return et is not None and not issubclass(et, KeyboardInterrupt)
