# Check it in a browser

For PRs with `App in PR: no`, skip this procedure, including the no-browser block. Use the project's tests and `Screen proof`. When only `Screen proof` changes, use it for pictures and still check live interactions.

Read this for anything a user sees: a page, a form, an email preview, a chart. A page read as HTML, or an API that returns 200, proves nothing about the screen.

## Open a browser of your own

Many runs share this machine and its browsers. Keep yours apart from theirs.

1. Use Playwright CLI (`playwright-cli`) or the browser tool the agent notes on main name. Use the tool's help for options. Skip the Playwright CLI skill, which uses a shared session and closes every browser.
2. Name the browser session `<run>`, your run's name, on every command. Never use its default session: every other run shares it. A job whose reference names no run (second look, repro, answer) names one `qa-<job>-<6 random letters from the OS>` and keeps every file it writes inside `maestro/evidence/<job>/<run>/` in the repo's shared git folder, none beside it.
3. Open it headless, in Playwright's Chromium (`chromium`), with its in-memory profile (no saved profile or logins) and a 15-minute idle timeout (900000 ms), so a run that dies doesn't hold its browser for an hour. If it has closed by the time you come back, open it again and walk the path from a fresh start.
4. Run every browser command from the evidence folder, so the snapshots, logs and screenshots it writes land there, not in the checkout. Give a file a bare name, never a path outside that folder.
5. When you finish or stop, close session `<run>` and only it. Never close or kill every session: that ends other runs' browsers mid-test.
6. With no browser at all, never guess from markup: mark each screen check `not checked: no browser`. In a test, reply `test: blocked`, with `no browser` under `Answer:`, as Phase D of [test-a-pr.md](test-a-pr.md) says.

## Check each changed screen

Steps 1 to 3 run on every changed screen. Steps 4 to 7 run only where a criterion names the case, or at tier 2. What a step finds fails a test only as Phase E of [test-a-pr.md](test-a-pr.md) says; the rest is a `New tickets:` line.

1. **The path.** Start logged out with empty storage and walk to the state the criterion names. Screenshot it as `<n>-<slug>-<width>.png`, then open the image and look at it: a page snapshot lists what is on the page, not how it looks.
2. **Sizes.** The phone and desktop widths the [build rules](../../maestro-working-principles/references/build.md#pull-requests) set, plus any the agent notes name. Nothing on the path cut off, overlapping or scrolling sideways.
3. **Words and requests.** No `undefined`, `NaN`, `[object Object]`, raw keys like `login.title` or placeholder text on the path. No failed request except the ones you caused, and none to a host you don't expect.
4. **States.** Loading, with the network slowed; empty; an error, with the API made to fail; very long text, non-Latin text and a name with an apostrophe; a list of hundreds.
5. **Hands.** Keyboard only: tab order, visible focus, Enter and Escape. Double-click every submit. Use back, reload mid-flow, and two tabs at once.
6. **Access.** Every input has a label and every image alt text. Run an accessibility checker if one is at hand.
7. **Nearby.** Screenshot one screen next to the change on both the main branch and `H`. Any difference the PR doesn't explain is a finding.
8. **Rerun.** Record the steps of each failure as Playwright code and save it in the evidence folder, so the engineer can replay it.
