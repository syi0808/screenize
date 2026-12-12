# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Core Principles

- **Simplicity First**: Make every change as simple as possible. Impact minimal code.
- **No Laziness**: Find root causes. No temporary fixes. Senior developer standards.
- **Minimal Impact**: Changes should only touch what's necessary. Avoid introducing bugs.

## Workflow Orchestration

### Plan Node Default

- Enter plan mode for ANY non-trivial task (3+ steps or architectural decisions).
- If something goes sideways, STOP and re-plan immediately — don't keep pushing.
- Use plan mode for verification steps, not just building.
- Write detailed specs upfront to reduce ambiguity.

### Subagent Strategy

- Use subagents liberally to keep main context window clean.
- Offload research, exploration, and parallel analysis to subagents.
- For complex problems, throw more compute at it via subagents.
- One task per subagent for focused execution.

### Self-Improvement Loop

- After ANY correction from the user: update `tasks/lessons.md` with the pattern.
- Write rules for yourself that prevent the same mistake.
- Ruthlessly iterate on these lessons until mistake rate drops.
- Review lessons at session start for relevant project.

### Verification Before Done

- Never mark a task complete without proving it works.
- Diff behavior between main and your changes when relevant.
- Ask yourself: "Would a staff engineer approve this?"
- Run build, check logs, demonstrate correctness.

### Demand Elegance (Balanced)

- For non-trivial changes: pause and ask "is there a more elegant way?"
- If a fix feels hacky: "Knowing everything I know now, implement the elegant solution."
- Skip this for simple, obvious fixes — don't over-engineer.
- Challenge your own work before presenting it.

### Autonomous Bug Fixing

- When given a bug report: just fix it. Don't ask for hand-holding.
- Point at logs, errors, failing tests — then resolve them.
- Zero context switching required from the user.
- Go fix failing CI tests without being told how.

## Task Management

1. **Plan First**: Write plan to `tasks/todo.md` with checkable items.
2. **Verify Plan**: Check in before starting implementation.
3. **Track Progress**: Mark items complete as you go.
4. **Explain Changes**: High-level summary at each step.
5. **Document Results**: Add review section to `tasks/todo.md`.
6. **Capture Lessons**: Update `tasks/lessons.md` after corrections.

## Language

All comments, code, commit messages, and documentation must be written in English. Do not use any other language.

## MANDATORY WORKFLOW

**Commit per unit:** Always commit after completing each individual feature or bug fix. Never bundle multiple changes into a single commit.

**Every task must follow this pattern:**

```
1. START  →  work-context-finder (check previous work)
2. WORK   →  implement the task
3. FINISH →  /log-work (document automatically)
```

### Before Starting Any Task

Run `work-context-finder` agent first (skip if continuing within same session):
```
Use Task tool with subagent_type="work-context-finder"
```

### After Completing Any Task

Execute `/log-work` skill automatically (do NOT ask for permission):
```
Use Skill tool with skill="work-logger"
```

## Build Commands

**Xcode (recommended):**

- Open `Screenize.xcodeproj`
- Cmd+B to build, Cmd+R to run

**Command Line:**

```bash
xcodebuild -project Screenize.xcodeproj -scheme Screenize -configuration Debug build
```

**Linting:**

```bash
./scripts/lint.sh          # Run SwiftLint
./scripts/lint.sh --fix    # Auto-fix violations
```

Configuration in `.swiftlint.yml`. Key limits: line length 140/200, file length 600/1000, function length 80/150. `force_cast` is warning-only (required by AXValue API); `force_try` is error.

**Permission Reset (when screen capture or microphone permissions break):**

```bash
tccutil reset ScreenCapture com.screenize.Screenize
tccutil reset Microphone com.screenize.Screenize
```

The ScreenizeTests scheme action runs XCTest. See [the studio notes](docs/studio.md) for verification commands, module responsibilities and timeline conventions.

## Architecture

Recording, editing and export share a v6 project. `StudioModel` and `CommandService` use the same `ProjectStore`, `CaptureSession`, `CameraPlan` and `Movie` implementations. The JSON Lines and MCP contracts are in [the automation guide](docs/automation.md).

Regenerate `Screenize.xcodeproj` from `project.yml` with XcodeGen when source files move. The application builds using Apple frameworks. The optional software media backend uses a locally installed FFmpeg executable.

## Conventions

- `@MainActor` on all major state classes; serial queue ownership for StreamWriter sample state
- Manager/Coordinator suffixes for orchestration classes
- Sendable types and dispatch queues for thread safety
- Keyframes always sorted by time within tracks (enforced by the camera planner)
- Normalized coordinates (0–1, bottom-left origin) for all internal position data
- Commit messages use imperative mood ("Add feature" not "Added feature")
