// TUI part of the job-stream plugin: above a session's composer, each job and
// Rex terminal the session started (index.ts follows them on cross.stream)
// with its latest lines, live, and for two minutes after it ends. It binds no
// keys.
import { Plugin } from "@opencode/plugin/tui";
import { createEffect, createSignal, For, onCleanup, Show } from "solid-js";
import * as M from "./model";
import { JobStream } from "./rpc";

type Context = Plugin.Context;

// Finished jobs leave the view without a server event, so re-check now and then.
const TICK = 10_000;

function color(context: Context, job: M.JobView) {
  const feedback = context.theme.text.feedback;
  if (!job.done) return feedback.info.base;
  return job.failed ? feedback.error.base : feedback.success.base;
}

function Jobs(props: { context: Context; sessionID: string }) {
  const { context } = props;
  const [jobs, setJobs] = createSignal<readonly M.JobView[]>([]);
  const [now, setNow] = createSignal(Date.now());
  const rpc = () => context.client.rpc(JobStream);
  const location = () =>
    context.data.session.get(props.sessionID)?.location ?? context.location;

  let busy = false;
  let again = false;
  const load = () => {
    if (busy) {
      again = true;
      return;
    }
    busy = true;
    const sessionID = props.sessionID;
    const where = location();
    void (
      where === undefined
        ? rpc().jobs({ sessionID })
        : rpc().jobs({ sessionID }, { location: where })
    )
      .then((answer) => {
        if (sessionID !== props.sessionID) return;
        setJobs(((answer as { jobs?: M.JobView[] }).jobs ?? []) as M.JobView[]);
        setNow(Date.now());
      })
      .catch(() => undefined)
      .finally(() => {
        busy = false;
        if (again) {
          again = false;
          load();
        }
      });
  };

  createEffect(() => {
    void props.sessionID;
    load();
  });
  const off = rpc().events.on("changed", (event) => {
    if ((event.data as { sessionID?: string }).sessionID === props.sessionID)
      load();
  });
  const timer = setInterval(() => setNow(Date.now()), TICK);
  onCleanup(() => {
    off();
    clearInterval(timer);
  });

  const shown = () => jobs().filter((job) => M.visible(job, now()));

  return (
    <Show when={shown().length > 0}>
      <box flexDirection="column" paddingLeft={1} paddingRight={1}>
        <For each={shown()}>
          {(job) => (
            <box flexDirection="column">
              <text fg={color(context, job)} wrapMode="none" truncate>
                {`${job.done ? (job.failed ? "✗" : "✓") : "…"} ${job.title}`}
              </text>
              <For each={job.lines}>
                {(line) => (
                  <text fg={context.theme.text.muted} wrapMode="none" truncate>
                    {`  ${line}`}
                  </text>
                )}
              </For>
            </box>
          )}
        </For>
      </box>
    </Show>
  );
}

export default Plugin.define({
  id: "dotfiles.job-stream.tui",
  setup(context) {
    return context.ui.slot({
      append: "session.composer.top",
      render: ({ sessionID }) => (
        <Jobs context={context} sessionID={sessionID} />
      ),
    });
  },
});
