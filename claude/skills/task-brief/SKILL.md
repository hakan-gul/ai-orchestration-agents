---
name: task-brief
description: Use when the user wants a prompt or brief for a large, long-running or overnight coding or design task, or asks to turn a rough idea into a task an agent can finish alone.
---

# Task brief

Turn a rough request into a brief that an agent can finish and check without help.
Read the project for the answers first. Ask at most three questions, only where a wrong guess would waste the run.

## Template

Drop lines that do not apply.

```
Goal: <the whole job, and what is true when it is done>
Inputs: <files, screenshots, sketches; attach images instead of describing them>
Check: <test, score, number to beat, or page to render and look at>
Must not change: <APIs, data, design parts>
Judged on: <what matters most to the reviewer>
Time: <target length; whether anyone will answer questions>
Rounds: <0 for a quick pass, 2 at most for user-facing work>
Report: <changes, how checked, what could not be checked, remaining weak spots>
```

## Choosing the content

- **Open-ended problem:** give the check and leave the approach open.
- **Quality work:** name the improvement ("product photos cropped to the same ratio, no cut-off text"), not "make it better".
- **Several sources:** also ask what in them contradicts each other.
- **Redesign:** attach a picture of the current state, say that unmarked parts stay, and write to a new folder so both can be compared.
- **Performance:** say what is slow, how to measure it and what must stay the same. Keep a change only if it is clearly faster and tests pass.
- **Animation:** say whether it runs live (for example 60 fps on a laptop) or is rendered offline.
- **User-facing result:** after the first full version, have a fresh subagent critique it, then fix the worst points.

## Effort and model

- Start at medium effort. Try low when the result is quick to check. Settings tuned for an older model need retesting.
- Opus 5.6: visual input, UI, 3D, problems with a score to beat, everyday features and fixes.
- Low effort on Opus or Sonnet 5.6: fast back-and-forth.
- Fable 5.2: leading other agents, or work left alone for days.
- These choices date quickly; prefer a comparison on the user's own task.

Give the finished brief in one code block, ready to paste. Do not start the task unless asked.

Background: https://claude.dev/blog/getting-the-most-out-of-opus-5-6/
