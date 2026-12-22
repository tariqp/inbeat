const esc = (text: string) =>
  text.replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' })[c]!);

const page = (title: string, body: string) => `<!doctype html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${esc(title)}</title><style>
:root{color-scheme:light dark;--page:#f3f3f1;--card:#fff;--line:#e6e5e1;--ink:#151515;--muted:#62625f;--on:#fff;--heart:#e0455e}
@media(prefers-color-scheme:dark){:root{--page:#0b0b0c;--card:#1d1d1e;--line:#333335;--ink:#f5f5f3;--muted:#a9a9b0;--on:#111;--heart:#f26a80}}
*{box-sizing:border-box}body{margin:0;min-height:100vh;padding:56px 20px 40px;background:var(--page);color:var(--ink);font:16px/1.4 -apple-system,system-ui,sans-serif}
main{max-width:400px;margin:auto;display:grid;gap:20px}svg{display:block;margin:auto}h1{margin:0;font-size:28px;font-weight:300;line-height:1.25;text-align:center;overflow-wrap:anywhere}
p{margin:0;color:var(--muted);font-size:14px;text-align:center;overflow-wrap:anywhere}form{display:grid;gap:10px}
.card{background:var(--card);border:1px solid var(--line);border-radius:20px;padding:2px 18px}.row{display:flex;gap:12px;align-items:center;min-height:68px}.row+.row{border-top:1px solid var(--line)}
.row span{flex:1}.row b{display:block;font-weight:600}.row small{font-weight:400;color:var(--muted);font-size:13px}input[type=checkbox]{width:24px;height:24px;accent-color:var(--ink)}
.b{display:flex;align-items:center;justify-content:center;min-height:52px;border:1px solid var(--ink);border-radius:16px;background:var(--ink);color:var(--on);font-family:inherit;font-size:16px;font-weight:600;text-decoration:none;cursor:pointer;width:100%}
.b.o{background:transparent;color:var(--ink);border-color:var(--line)}label{font-size:14px;font-weight:600}
.code{height:56px;border:1px solid var(--line);border-radius:16px;background:var(--card);color:var(--ink);text-align:center;font:600 22px ui-monospace,Menlo,monospace;letter-spacing:.15em;text-transform:uppercase;width:100%}
.err{color:var(--heart)}
</style></head><body><main>
<svg width="72" height="50" viewBox="2 18 120 84" role="img" aria-label="inbeat"><path d="M8 66H34L42 26L50 94L57 66H76" fill="none" stroke="currentColor" stroke-width="8" stroke-linecap="round" stroke-linejoin="round"/><circle cx="98" cy="66" r="9" fill="var(--heart)"/><circle cx="98" cy="66" r="17" fill="none" stroke="var(--heart)" stroke-width="5" opacity=".35"/></svg>
${body}</main></body></html>`;

export const messagePage = (title: string, text: string) => page(title, `<h1 data-testid="message_title">${esc(title)}</h1><p data-testid="message_text">${esc(text)}</p>`);

export function signInPage(o: { request: string; agent?: string; apple: boolean; google: boolean; error?: string }) {
  const r = encodeURIComponent(o.request);
  const code = o.agent
    ? `<form method="post" action="/login/code"><input type="hidden" name="r" value="${esc(o.request)}">
<label for="code">Code from the inbeat app</label>
<input class="code" id="code" data-testid="connect_code" name="code" maxlength="9" autocomplete="one-time-code" autocapitalize="characters" spellcheck="false" required autofocus>
<button class="b" data-testid="connect_code_submit">Continue</button></form><p>In the app: Connect an agent › Show code.</p>`
    : '';
  const buttons =
    (o.apple ? `<a class="b o" data-testid="sign_in_apple" href="/login/start/apple?r=${r}">Continue with Apple</a>` : '') +
    (o.google ? `<a class="b o" data-testid="sign_in_google" href="/login/start/google?r=${r}">Continue with Google</a>` : '');
  return page('Sign in to inbeat', `<h1 data-testid="sign_in_title">${o.agent ? `Connect ${esc(o.agent)}` : 'Sign in to inbeat'}</h1>
${o.error ? `<p class="err" data-testid="sign_in_error" role="alert">${esc(o.error)}</p>` : ''}${code}${buttons}`);
}

export const consentPage = (o: { request: string; agent: string; returnsTo: string; canSend: boolean }) =>
  page(`Let ${o.agent} use inbeat?`, `<h1 data-testid="consent_title">Let ${esc(o.agent)} use inbeat?</h1><p data-testid="consent_returns_to">You will return to ${esc(o.returnsTo)}</p>
<form method="post" action="/login/decide"><input type="hidden" name="r" value="${esc(o.request)}">
<div class="card"><div class="row"><span><b>Read your Health data</b><small>Everything you share in the app</small></span></div>
${o.canSend ? '<label class="row"><span><b>Send workouts to your watch</b><small>Turn off for read only</small></span><input type="checkbox" data-testid="consent_send" name="send" value="1" checked></label>' : ''}</div>
<button class="b" data-testid="consent_allow" name="allow" value="1">Allow</button><button class="b o" data-testid="consent_cancel" name="allow" value="0">Cancel</button></form>
<p>Remove it any time in the inbeat app.</p>`);
