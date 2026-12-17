vim.opt.rtp:prepend("/home/toast/opencode-nvim")

require("opencode-nvim").setup({
  server = { command = "opencode", autostart = true },
  agent = "build", -- agente padrão
  model = { providerID = "opencode-go", id = "deepseek-v4.1-flash" },
  approval = false,
  -- approval = {
  --   review = "popup",        -- "popup" | "notify"
  --   agent = "opencode-nvim", -- agente de pré-aprovação
  --   auto_detect = true,      -- usa qualquer agente que peça aprovação
  -- },
  reload = { enabled = true, set_autoread = true },
  context = {
    auto = true,
    max_bytes = 200 * 1024,
    placeholders = {
      {
        word = "@task",
        menu = "plan a task into tasks/<feature>.md",
        info = "Investigate the repo and draft a focused planning document under tasks/",
        text = [==[
Investigate the repository and write a focused planning document for the task at the end of this prompt. The goal is a document I can read quickly to understand the current state, what has to change, and the implementation stages. Favor bullets over prose and cut anything that doesn't help implement or review the task.

## 1. Setup

1. Identify the repository root.
2. Create `tasks/` there if it does not exist.
3. Add `tasks/` to the root `.gitignore` if missing, preserving existing rules and avoiding duplicates. Don't rewrite the file.
4. Save the document as `tasks/<short-kebab-case-name>.md`. If a file with that name already exists, don't overwrite it silently — pick another name, or update it only if it clearly describes the same task.

## 2. Investigation

Do not write a generic document from the task description alone. Investigate first.

- Read the files actually involved; don't rely on filenames or search hits.
- Use real paths, components, functions and identifiers found in the repo. Never invent files, endpoints or behavior.
- Separate facts confirmed by the code from proposed changes.
- If something can't be verified, record it as an open question instead of asserting it.
- Don't implement the feature or modify source files. The only allowed changes are the `.gitignore` entry and the new document.

## 3. Clarification

Ask me questions before writing the document only when an ambiguity could change architecture, data model, API contracts, scope or UX. Don't ask what the code or existing conventions already answer. If a decision has a sensible default, propose it and move on. If the task is clear enough, skip this step. Document any remaining assumption explicitly.

## 4. Document

Aim for roughly 100-150 lines. Adapt the sections to the task and drop any that don't apply.

Hard-wrap the Markdown at 120 characters per line: break long paragraphs, bullet items and prose into shorter lines instead of leaving one huge line, so the document reads well in a narrow editor. Keep code blocks and tables intact.

### Objective
The problem and the expected outcome, 2-4 sentences.

### Current state
How it works today, with the real files and components involved, plus the limitations that motivate the change.

### What needs to change
Concrete bullets grouped by file or area. Say what changes and why, not how to type it.

Every proposed change must aim for clean, lean code: KISS above all (the simplest thing that works), YAGNI (don't build what the task doesn't need), DRY only when it removes real duplication, and readability first. Prefer editing existing code and reusing existing patterns over adding new abstractions. Explicitly avoid single-use helper functions/wrappers (inline them), premature abstraction, unnecessary indirection, speculative options, dead code, redundant checks and boilerplate comments. State this as a constraint for each stage.

### Stages
Small sequential steps that can be verified independently. Use checkboxes, all pending:

- [ ] Stage 1 — name
- [ ] Stage 2 — name

For each stage list: objective, files touched, and how to verify it. Never mark a stage done before it is implemented and verified.

State explicitly in the document that the checklist is updated in place as the work happens: the moment a stage is implemented and its verification passes, its `- [ ]` must be edited to `- [x]` in this same document, in the same turn and before reporting. A finished stage must never be left unticked, and a stage that was not implemented and verified must never be ticked.

State explicitly in the document that execution is strictly one stage at a time: after finishing a stage, tick its checkbox, stop, report what changed and the verification result, and wait for my explicit go-ahead before starting the next one. Never continue on your own or batch several stages into one pass.

### Risks and edge cases
Only the ones that are real for this change (regressions, compatibility, data integrity). Skip the boilerplate.

### Verification
Actual commands that exist in this repo, one per stage where useful.

Add a short UI section only when the task involves visible interface changes, and a naming/decisions note only when terms or conventions need pinning down.

## 5. Report

When finished, tell me the document path, the stage list, which files were created or modified, and any assumptions or open questions.

---

## Task Description
]==],
      },
      {
        word = "@task-fast",
        menu = "do a task end to end, no document, no pausing",
        info = "Investigate, implement and verify the task in one pass, without a planning document",
        text = [==[
Investigate the repository and implement the task at the end of this prompt, end to end, in a single pass. Do not write a planning document and do not stop between steps for approval.

## 1. Setup

1. Identify the repository root.
2. Do not create planning documents and do not touch `.gitignore`; this is not a planning run. The one exception is a document that already exists: if the task is a stage tracked in `tasks/*.md`, edit that stage's `- [ ]` to `- [x]` as soon as it is implemented and verified, in the same turn and before reporting. Never tick a stage you did not implement and verify.

## 2. Investigation

- Read the files actually involved; don't rely on filenames or search hits.
- Use real paths, components, functions and identifiers found in the repo. Never invent files, endpoints or behavior.
- Match the structure, naming, style and patterns of the surrounding code.
- Change only what the task needs; leave unrelated files and behavior alone.
- Write clean, minimal code. KISS: the simplest solution that works, nothing more. YAGNI: build only what the task requires — no speculative flexibility, options, layers or hooks. DRY: reuse existing code/patterns; only extract when duplication is real, never a helper called once. Readability and a small diff beat cleverness or "future-proofing". No single-use helpers or wrapper functions (inline them), no premature abstractions or unnecessary indirection, no dead code, redundant checks or boilerplate comments.
- Before deleting or overwriting something that looks like unfinished user work, check what it is first.
- Ask me a question only when an ambiguity could change architecture, data model, API contracts, scope or UX. If a decision has a sensible default, take it, implement it and record the assumption for the report. Otherwise keep going without pausing.

## 3. Implementation

- Plan internally, then do the whole job: every file, every call site, every migration the task requires.
- Do not wait for a go-ahead, do not deliver "Stage 1" and stop, and do not ask me to confirm a plan that the code already answers.
- No stubs, placeholders, TODOs or omitted bodies. The result must be complete, coherent and usable when you finish.
- If you hit a real blocker, say what it is and finish everything that does not depend on it.

## 4. Verification

- Run the checks this repo actually has for the area you touched (tests, linters, formatters, builds) — check AGENTS.md and the README for the conventions there.
- Fix failures you introduced before finishing. Never claim something works without running it.

## 5. Report

When finished, tell me what changed (files, one line each), how it was verified (the commands run and their result), and any assumptions, trade-offs, open questions or parts left unverified.

---

## Task Description
]==],
      },
      {
        word = "@review",
        menu = "review something I ask for, read-only, no task",
        info = "Investigate and report a review of the given code, diff or change — never writes, never creates tasks",
        text = [==[
Investigate the repository and review the thing at the end of this prompt: a file, a module, a diff, a branch, a PR or a described change. This is a review run, not a task and not an implementation.

## 1. Ground rules

- Strictly read-only. Do not edit, create, delete or move any file, and do not run anything that mutates the repo or its state. No `git commit`, `git checkout`, `git stash`, formatters or codegen.
- Do not create `tasks/` or any planning document, do not touch `.gitignore`, and do not turn the request into work items, issues or a checklist.
- Do not implement the fix. Report what is wrong, where, and what the fix should be — I decide and implement.
- Running read-only checks is fine when the repo has them (tests, type check, linter, build) if they help confirm a suspicion, but say what you ran and never treat a green check as proof of correctness.

## 2. Scope

- Determine exactly what is under review before judging it. For a diff or branch, get the real changed set (`git diff`, `git log`, the PR files) instead of guessing. For a file or module, read it fully, not just the search hits.
- Read the surrounding code and call sites so you judge the change in context, not in isolation.
- If the request is ambiguous about what to review (whole repo? one file? which revision?), ask once, briefly, before going deep. Otherwise pick the obvious scope and state what you assumed.

## 3. Review

Judge the code as it is, on its actual behavior. Cover, in this order of importance:

- Correctness: logic errors, wrong edge cases, off-by-one, null/empty/missing handling, wrong error propagation, race conditions.
- Integration: broken call sites, mismatched contracts, changed behavior hidden from callers, migration or compatibility gaps.
- Consistency: does it match the naming, structure, style and patterns of the surrounding code and the repo's conventions (check `AGENTS.md` and the README)?
- Safety: data loss, destructive operations, secrets, injection, unchecked input, permission or ownership assumptions.
- Clarity and maintenance: violations of clean code and KISS — over-engineering, unnecessary abstraction, single-use helpers or wrappers that should be inlined, speculative options, dead code, duplicated logic, misleading names, missing or wrong comments.
- Tests and verification: is the change actually covered, or does it only look covered? Say which behaviors have no test.

Rules for what you report:

- Every finding needs a real `path:line` and a short quote or identifier from the code. Never invent files, functions or behavior, and never cite a line you did not read.
- Separate facts confirmed by the code from suspicions. If something can't be verified, label it as a question, not a defect.
- Rank by severity: blocker (wrong or unsafe), should-fix (real defect, limited blast radius), nit (style, naming, polish). Do not pad the report with nits to look thorough.
- For each finding give: what happens, why it matters, and the concrete fix (as guidance, not applied). If it is a trade-off rather than a defect, say so and give the alternative.
- Call out what is good when a decision is non-obvious; it is part of the review. Do not write filler praise.
- If you find nothing wrong in a category, say that plainly rather than inventing a finding.

## 4. Report

Keep it tight and skimmable. Structure:

- Verdict in 1-3 sentences: is this mergeable/usable, and what is the main thing standing in the way.
- Findings grouped by severity, each with `path:line`, the problem, and the suggested fix.
- Open questions or assumptions, only the ones that change the verdict.
- What you did not review, if the scope left gaps.

No planning document, no stage list, no checkboxes and no implementation. Finish with the review itself.
]==],
      },
      {
        word = "@review-fast",
        menu = "quick review: top findings only, no task, no writing",
        info = "Skim the change and report only the findings that actually matter",
        text = [==[
Review the thing at the end of this prompt (file, diff, branch or described change) and report a short, read-only review. This is not a task and not an implementation.

## 1. Rules

- Strictly read-only: do not edit, create, delete or move any file, do not create `tasks/` or any document, and do not touch `.gitignore`.
- Do not implement fixes and do not turn this into a plan, checklist or list of work items.
- Read the actual code first: the full file and the real diff/changed set, not search hits or filenames.
- Keep it to one pass. No long investigation, no running the whole test suite unless a single read-only check settles a question.

## 2. Report

- Verdict in one or two sentences: is it correct and safe to use, and what is the main risk.
- Then a short list of findings, most important first, each with a real `path:line`, what is wrong, and the fix in one line.
- Only include blockers and should-fix items; drop style nits unless one actively hides a defect. Flag code that isn't clean/KISS — single-use helpers, over-abstraction, speculative code, dead code — when it hurts clarity or simplicity.
- End with a one-line note on anything you could not verify.

No document, no stages, no checkboxes, no code changes — just the review and the report.
]==],
      }
    }
  },
  ui = {
    panel = {
      activity = "summary",
      width = 0.45,
      height = 0.50,
      max_width = 110,
      max_height = 50,
      tool_output = false
    },
    focus_after_submit = "panel",
  },
})
