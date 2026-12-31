// Shared helpers for all pages. Plain JS; the one library is supabase-js, for accounts.

const CFG = window.PICKEM_CONFIG || {};
const TZ = "America/Los_Angeles";

function isConfigured() {
  return CFG.supabaseUrl && !CFG.supabaseUrl.includes("YOUR-PROJECT");
}

// supabase-js handles sign-in and keeps the session fresh; data requests below
// stay plain fetch() and carry the signed-in player's session.
const sb = isConfigured() ? supabase.createClient(CFG.supabaseUrl, CFG.supabaseAnonKey) : null;

async function api(path, options = {}) {
  const headers = { apikey: CFG.supabaseAnonKey, "Content-Type": "application/json" };
  const { data } = await sb.auth.getSession();
  if (data.session) headers.Authorization = `Bearer ${data.session.access_token}`;
  // Legacy anon keys are JWTs and also go in Authorization. New sb_publishable_ keys don't.
  else if (!CFG.supabaseAnonKey.startsWith("sb_")) headers.Authorization = `Bearer ${CFG.supabaseAnonKey}`;
  const res = await fetch(`${CFG.supabaseUrl}/rest/v1/${path}`, { ...options, headers });
  const text = await res.text();
  const body = text ? JSON.parse(text) : null;
  if (!res.ok) throw new Error((body && body.message) || `Request failed (${res.status})`);
  return body;
}

function rpc(name, args) {
  return api(`rpc/${name}`, { method: "POST", body: JSON.stringify(args) });
}

// Count something a player did, in Umami's Events. Send the event's name only:
// never a name, email, league or team. Does nothing if Umami is blocked or hasn't
// loaded. The request outlives the page, so it's safe right before a reload.
function track(event) {
  window.umami?.track?.(event);
}

// ---------- Accounts ----------
// Members only: every page calls startPage() first. It resolves to the signed-in
// player, or null when it showed a sign-in or password form instead.

// needsLeague: false for the pages a player in no league can still use.
// signInNote: HTML shown above the sign-in form.
// inviteCode: from an invite link; lets a visitor create an account.
async function startPage(main, { needsLeague = true, signInNote = "", inviteCode = "" } = {}) {
  if (!isConfigured()) {
    showNotice(main, "<strong>Not connected yet.</strong> The database is still being set up. Check back soon.");
    return null;
  }
  const oldLink = retireOldLink();
  const { data } = await sb.auth.getSession();
  if (!data.session) {
    showSignIn(main, oldLink
      ? "<strong>Private links have been retired.</strong> Sign in with your email instead. Your picks and points are all still here."
      : signInNote, inviteCode);
    return null;
  }
  let me, leagues;
  try {
    [[me], leagues] = await Promise.all([rpc("get_me", {}), loadLeagues()]);
  } catch (e) {
    showNotice(main, `Couldn't load your account: ${esc(e.message)}`, true);
    return null;
  }
  const league = currentLeague(leagues);
  if (league) showLeagueName(league.name);
  showAccountMenu(me, data.session.user.email, league?.is_commissioner);
  if (!me) {
    showFirstName(main);
    return null;
  }
  if (me.must_change_password) {
    showPasswordForm(main, true);
    return null;
  }
  if (needsLeague && leagues && !leagues.length) {
    showNotice(main, `<strong>You're not in a league yet.</strong> Open the invite link you were sent,
      or <a href="leagues.html">create your own league</a>.`);
    return null;
  }
  return { ...me, league, leagues };
}

// The player's leagues: league_id, name, slate_size, is_commissioner. Null if they
// can't load: picks and standings then fall back to the first league (loadWeeks).
async function loadLeagues() {
  try {
    return await rpc("get_my_leagues", {});
  } catch {
    return null;
  }
}

// The league this device is showing: the last one chosen, or the player's first.
const LEAGUE_KEY = "pickem_league";

function currentLeague(leagues) {
  let chosen = null;
  try {
    chosen = Number(localStorage.getItem(LEAGUE_KEY));
  } catch { /* storage blocked: use the first league */ }
  return leagues?.find((l) => l.league_id === chosen) || leagues?.[0] || null;
}

function chooseLeague(leagueId) {
  try {
    localStorage.setItem(LEAGUE_KEY, leagueId);
  } catch { /* storage blocked: the choice can't be kept */ }
}

function showLeagueName(name) {
  document.querySelector("header h1").textContent = `🏀 ${name}`;
}

// Private links (?t=…) were retired at the cutover. Drop any old token from the
// address bar and this device; returns true if there was one.
function retireOldLink() {
  const params = new URLSearchParams(location.search);
  let had = params.has("t");
  try {
    if (localStorage.getItem("pickem_token")) had = true;
    localStorage.removeItem("pickem_token");
  } catch { /* storage blocked: nothing to clear */ }
  if (params.has("t")) {
    params.delete("t");
    const query = params.toString();
    history.replaceState(null, "", location.pathname + (query ? `?${query}` : "") + location.hash);
  }
  return had;
}

// Who to ask for help. Until sign-up emails exist, a person does what they would.
function contactLink(text) {
  return `<a href="mailto:${esc(CFG.contactEmail)}">${esc(text)}</a>`;
}

// Can visitors create an account? Supabase has the switch (Authentication → Sign In
// / Providers), so opening or closing sign-up needs no site change. It also needs
// "Confirm email" off, since no emails are sent, and either invite-only sign-up
// or the bot check set up.
let signUpCheck;
function signUpOpen() {
  signUpCheck ??= (async () => {
    if (!CFG.inviteOnly && !CFG.turnstileSiteKey) return false;
    try {
      const res = await fetch(`${CFG.supabaseUrl}/auth/v1/settings`, { headers: { apikey: CFG.supabaseAnonKey } });
      const settings = await res.json();
      return settings.disable_signup === false && settings.mailer_autoconfirm === true;
    } catch {
      return false;
    }
  })();
  return signUpCheck;
}

// Cloudflare Turnstile, the bot check on the sign-in and sign-up forms. token()
// waits up to 15 seconds and resolves undefined if there's no answer; Supabase
// then decides whether to let the request through. Each token works once.
function botCheck(box) {
  if (!CFG.turnstileSiteKey) return { token: async () => undefined, reset() {} };
  let widget, token;
  let blocked = false;  // Cloudflare's script couldn't load, so don't wait for it
  let waiting = [];  // submits waiting for an answer
  const settle = (value) => {
    token = value;
    waiting.forEach((done) => done(value));
    waiting = [];
  };
  loadTurnstile().then(() => {
    if (!box.isConnected) return;  // the player moved to another form meanwhile
    widget = turnstile.render(box, {
      sitekey: CFG.turnstileSiteKey,
      theme: "dark",
      size: "flexible",
      callback: settle,
      "expired-callback": () => { token = undefined; },  // it gets a new one by itself
      "error-callback": () => settle(undefined),
    });
  }).catch(() => {
    blocked = true;
    settle(undefined);
  });
  return {
    token: () => (token || blocked ? Promise.resolve(token) : new Promise((done) => {
      waiting.push(done);
      setTimeout(done, 15000);
    })),
    reset() {
      token = undefined;
      if (widget !== undefined) turnstile.reset(widget);
    },
  };
}

// Cloudflare requires loading this from their address, not a saved copy.
let turnstileScript;
function loadTurnstile() {
  turnstileScript ??= new Promise((resolve, reject) => {
    const script = document.createElement("script");
    script.src = "https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit";
    script.onload = resolve;
    script.onerror = reject;
    document.head.append(script);
  });
  return turnstileScript;
}

const BOT_CHECK_FAILED = "<strong>The bot check didn't finish.</strong> Reload the page and try again. " +
  "An ad blocker or VPN can get in its way.";

// note: HTML shown above the form, on both the sign-in and create-account views.
function showSignIn(main, note = "", inviteCode = "") {
  document.title = "Sign in · NBA Pick'em";
  main.innerHTML = `
    ${note ? `<div class="notice">${note}</div>` : ""}
    <div id="form-error" role="alert"></div>
    <form class="card" id="signin" novalidate>
      <h2>Sign in</h2>
      <p>Pick NBA winners against your friends each week. <a href="how-it-works.html">See how it works</a></p>
      <label for="email">Email</label>
      <input id="email" name="email" type="email" autocomplete="email" inputmode="email"
             autocapitalize="none" spellcheck="false">
      <label for="password">Password</label>
      <input id="password" name="password" type="password" autocomplete="current-password">
      <div class="bot-check"></div>
      <button class="btn" type="submit">Sign in</button>
      <p class="help">Forgot your password? ${contactLink("Email support")} from the address you sign in with.</p>
      <div id="new-here"></div>
    </form>`;
  const form = main.querySelector("#signin");
  const check = botCheck(form.querySelector(".bot-check"));
  signUpOpen().then((open) => {
    const box = form.querySelector("#new-here");
    if (!open) {
      box.innerHTML = `<p class="help">New here? ${contactLink("Email support")} for an account.</p>`;
      return;
    }
    if (CFG.inviteOnly && !inviteCode) {
      box.innerHTML = `<p class="help">New here? Open your invite link to create an account. No link? Ask your
        league's commissioner for one.</p>`;
      return;
    }
    box.innerHTML = `<button class="btn secondary" type="button">Create an account</button>`;
    box.querySelector("button").addEventListener("click", () => {
      showSignUp(main, note, inviteCode);
      main.querySelector("#email").focus();
    });
  });
  form.addEventListener("submit", async (e) => {
    e.preventDefault();
    const email = form.email.value.trim();
    const password = form.password.value;
    if (!email || !password) {
      formError(main, "Enter your email and password.", email ? form.password : form.email);
      return;
    }
    setBusy(form, "Signing in…");
    const captchaToken = await check.token();
    const { error } = await sb.auth.signInWithPassword({ email, password, options: { captchaToken } });
    if (error) {
      setBusy(form, null);
      check.reset();
      formError(main, /captcha/i.test(error.message) ? BOT_CHECK_FAILED
        : /invalid login credentials/i.test(error.message)
        ? `<strong>Wrong email or password.</strong> Try again, or ${contactLink("email support")} for a new password.`
        : `Couldn't sign in: ${esc(error.message)}`, form.password);
      return;
    }
    track("Signed in");
    location.reload();
  });
}

function showSignUp(main, note = "", inviteCode = "") {
  document.title = "Create an account · NBA Pick'em";
  main.innerHTML = `
    ${note ? `<div class="notice">${note}</div>` : ""}
    <div id="form-error" role="alert"></div>
    <form class="card" id="signup" novalidate>
      <h2>Create an account</h2>
      <label for="email">Email</label>
      <input id="email" name="email" type="email" autocomplete="email" inputmode="email"
             autocapitalize="none" spellcheck="false" aria-describedby="email-hint">
      <p class="hint" id="email-hint">Check the spelling: we don't send a confirmation. You sign in with it, and need
        it if you forget your password.</p>
      <label for="password">Password</label>
      <input id="password" name="password" type="password" autocomplete="new-password" aria-describedby="pw-hint">
      <p class="hint" id="pw-hint">At least 8 characters.</p>
      <label for="confirm-password">Confirm password</label>
      <input id="confirm-password" name="confirm" type="password" autocomplete="new-password">
      <div class="bot-check"></div>
      <button class="btn" type="submit">Create account</button>
      <p class="help">What we keep and who sees it: <a href="privacy.html">Privacy</a></p>
      <button class="btn secondary" type="button" id="to-signin">I have an account</button>
    </form>`;
  const form = main.querySelector("#signup");
  const check = botCheck(form.querySelector(".bot-check"));
  main.querySelector("#to-signin").addEventListener("click", () => {
    showSignIn(main, note, inviteCode);
    main.querySelector("#email").focus();
  });
  form.addEventListener("submit", async (e) => {
    e.preventDefault();
    const email = form.email.value.trim();
    const password = form.password.value;
    if (!form.email.validity.valid || !email) {
      formError(main, "Enter your email address, like name@example.com.", form.email);
      return;
    }
    if (password.length < 8) {
      formError(main, "Your password needs at least 8 characters.", form.password);
      return;
    }
    if (password !== form.confirm.value) {
      formError(main, "The two passwords don't match.", form.confirm);
      return;
    }
    setBusy(form, "Creating…");
    const captchaToken = await check.token();
    const { data, error } = await sb.auth.signUp({
      email, password, options: { captchaToken, data: { invite_code: inviteCode } },  // see check_sign_up()
    });
    if (error || !data.session) {
      setBusy(form, null);
      check.reset();
      const message = error ? error.message : "";
      if (/already registered|already exists/i.test(message)) {
        formError(main, `<strong>That email already has an account.</strong> Sign in instead, or
          ${contactLink("email support")} for a new password.`, form.email);
      } else {
        formError(main, /captcha/i.test(message) ? BOT_CHECK_FAILED
          : `<strong>Account NOT created.</strong> ${esc(message)} ${contactLink("Email support")} if it keeps happening.`);
        form.querySelector("button").focus();
      }
      return;
    }
    track("Account created");
    location.reload();  // signed in: next is showFirstName
  });
}

// A new account's first step: the name other players see. Creates the player.
function showFirstName(main) {
  document.title = "Pick your name · NBA Pick'em";
  main.innerHTML = `
    <div id="form-error" role="alert"></div>
    <form class="card" id="first-name" novalidate>
      <h2>Pick your name</h2>
      <label for="display-name">Name</label>
      <input id="display-name" name="displayName" type="text" maxlength="20" autocomplete="nickname"
             spellcheck="false" aria-describedby="display-name-hint">
      <p class="hint" id="display-name-hint">Up to 20 characters. Players in your leagues see it in the standings and picks.
        You can change it later.</p>
      <button class="btn" type="submit">Continue</button>
    </form>`;
  const form = main.querySelector("#first-name");
  form.displayName.focus();
  form.addEventListener("submit", async (e) => {
    e.preventDefault();
    const name = form.displayName.value.trim();
    if (!name) {
      formError(main, "Enter a name.", form.displayName);
      return;
    }
    clearFormError(main);
    setBusy(form, "Saving…");
    try {
      await rpc("create_player", { p_name: name });
    } catch (err) {
      setBusy(form, null);
      formError(main, `<strong>Name NOT saved:</strong> ${esc(err.message)}`, form.displayName);
      return;
    }
    location.reload();
  });
}

// required: first sign-in or after a reset (no way around it); otherwise
// "Change password" from the account menu.
async function showPasswordForm(main, required) {
  const { data } = await sb.auth.getSession();
  const email = data.session?.user.email || "";
  document.title = `${required ? "Set" : "Change"} your password · NBA Pick'em`;
  main.innerHTML = `
    ${required ? `<div class="notice"><strong>Welcome!</strong> You signed in with a temporary password.
      Choose your own to continue.</div>` : ""}
    <div id="form-error" role="alert"></div>
    <form class="card" id="setpw" novalidate>
      <h2>${required ? "Set" : "Change"} your password</h2>
      <input type="email" name="username" autocomplete="username" value="${esc(email)}" hidden>
      <label for="new-password">New password</label>
      <input id="new-password" name="password" type="password" autocomplete="new-password" aria-describedby="pw-hint">
      <p class="hint" id="pw-hint">At least 8 characters.</p>
      <label for="confirm-password">Confirm password</label>
      <input id="confirm-password" name="confirm" type="password" autocomplete="new-password">
      <button class="btn" type="submit">Save password</button>
      ${required ? "" : `<button class="btn secondary" type="button" id="cancel">Cancel</button>`}
    </form>`;
  const form = main.querySelector("#setpw");
  main.querySelector("#cancel")?.addEventListener("click", () => location.reload());
  form.addEventListener("submit", async (e) => {
    e.preventDefault();
    const password = form.password.value;
    if (password.length < 8) {
      formError(main, "Your password needs at least 8 characters.", form.password);
      return;
    }
    if (password !== form.confirm.value) {
      formError(main, "The two passwords don't match.", form.confirm);
      return;
    }
    setBusy(form, "Saving…");
    const { error } = await sb.auth.updateUser({ password });
    if (error) {
      setBusy(form, null);
      formError(main, `Password not saved: ${esc(error.message)}`, form.password);
      return;
    }
    try {
      await rpc("password_changed", {});
    } catch { /* the password itself is saved; worst case the form shows again */ }
    document.title = "Password saved · NBA Pick'em";
    main.innerHTML = `<div class="notice" role="status"><strong>✓ Password saved.</strong>
      Use it next time you sign in.</div>
      <button class="btn" type="button" id="continue">Continue</button>`;
    // Reload rather than link: keeps the invite code in join.html's address.
    main.querySelector("#continue").addEventListener("click", () => location.reload());
  });
}

// "Change name" from the account menu. The database tidies the name and refuses
// one that's taken (change_name).
function showNameForm(main, me) {
  document.title = "Change your name · NBA Pick'em";
  main.innerHTML = `
    <div id="form-error" role="alert"></div>
    <div id="form-status" role="status"></div>
    <form class="card" id="setname" novalidate>
      <h2>Change your name</h2>
      <label for="display-name">Name</label>
      <input id="display-name" name="displayName" type="text" maxlength="20" autocomplete="nickname"
             spellcheck="false" value="${esc(me.display_name)}" aria-describedby="display-name-hint">
      <p class="hint" id="display-name-hint">Up to 20 characters. Players in your leagues see it in the
        standings and picks, past weeks included. Your picks and points stay with you.</p>
      <button class="btn" type="submit">Save name</button>
      <button class="btn secondary" type="button" id="cancel">Cancel</button>
    </form>`;
  const form = main.querySelector("#setname");
  const button = form.querySelector("button[type=submit]");
  const cancel = main.querySelector("#cancel");
  const status = main.querySelector("#form-status");
  cancel.addEventListener("click", () => location.reload());
  form.displayName.focus();
  form.addEventListener("submit", async (e) => {
    e.preventDefault();
    status.innerHTML = "";
    const name = form.displayName.value.trim();
    if (!name) {
      formError(main, "Enter a name.", form.displayName);
      return;
    }
    clearFormError(main);
    setBusy(form, "Saving…");
    try {
      me.display_name = await rpc("change_name", { p_name: name });
    } catch (err) {
      setBusy(form, null);
      formError(main, `<strong>Name NOT saved:</strong> ${esc(err.message)}`, form.displayName);
      return;
    }
    setBusy(form, null);
    button.focus();  // disabling it while saving dropped keyboard focus
    form.displayName.value = me.display_name;
    document.getElementById("account-name").textContent = me.display_name;
    cancel.textContent = "Done";
    showNotice(status, `<strong>✓ Name saved.</strong> You're now ${esc(me.display_name)}.`);
  });
}

// me: the player, or undefined if this account isn't one (then the email shows).
function showAccountMenu(me, email, isCommissioner) {
  const box = document.getElementById("account");
  if (!box) return;
  box.innerHTML = `
    <button type="button" class="account-btn" aria-expanded="false" aria-controls="account-menu">
      <span class="sr-only">Account menu: </span><span id="account-name">${esc(me ? me.display_name : email)}</span> <span aria-hidden="true">▾</span>
    </button>
    <div class="menu-list" id="account-menu" hidden>
      ${isCommissioner ? `<button type="button" data-action="settings">League settings</button>` : ""}
      ${me ? `<button type="button" data-action="leagues">My leagues</button>` : ""}
      ${me ? `<button type="button" data-action="name">Change name</button>` : ""}
      <button type="button" data-action="password">Change password</button>
      <button type="button" data-action="signout">Sign out</button>
    </div>`;
  const button = box.querySelector(".account-btn");
  const menu = box.querySelector(".menu-list");
  const setOpen = (open) => {
    menu.hidden = !open;
    button.setAttribute("aria-expanded", String(open));
  };
  button.addEventListener("click", () => {
    setOpen(menu.hidden);
    if (!menu.hidden) menu.querySelector("button").focus();
  });
  box.addEventListener("keydown", (e) => {
    if (e.key === "Escape" && !menu.hidden) {
      setOpen(false);
      button.focus();
    }
  });
  box.addEventListener("focusout", (e) => {
    if (!box.contains(e.relatedTarget)) setOpen(false);
  });
  // A press must not move focus first: Safari would blur the menu, close it via
  // focusout, and the click would land on nothing.
  box.addEventListener("mousedown", (e) => e.preventDefault());
  document.addEventListener("click", (e) => {
    if (!box.contains(e.target)) setOpen(false);
  });
  menu.addEventListener("click", async (e) => {
    const action = e.target.closest("button")?.dataset.action;
    if (action === "signout") {
      await sb.auth.signOut({ scope: "local" });  // this device only
      location.href = "index.html";
    } else if (action === "settings") {
      location.href = "settings.html";
    } else if (action === "leagues") {
      location.href = "leagues.html";
    } else if (action === "name") {
      setOpen(false);
      showNameForm(document.querySelector("main"), me);
    } else if (action === "password") {
      setOpen(false);
      showPasswordForm(document.querySelector("main"), false);
    }
  });
}

// Show a form error (announced by screen readers via role="alert") and move
// focus to the field to fix.
function formError(main, html, field) {
  clearFormError(main);
  showNotice(main.querySelector("#form-error"), html, true);
  if (field) {
    field.setAttribute("aria-invalid", "true");
    field.focus();
  }
}

function clearFormError(main) {
  main.querySelector("#form-error").innerHTML = "";
  main.querySelectorAll("input").forEach((i) => i.removeAttribute("aria-invalid"));
}

// A button that asks before doing something that can't be undone: it swaps itself
// for the question with Yes / Cancel, and Cancel brings it back.
function confirmButton(button, question, yesLabel, action) {
  button.addEventListener("click", () => {
    const box = document.createElement("div");
    box.className = "confirm";
    box.setAttribute("role", "group");
    box.setAttribute("aria-label", question);
    box.innerHTML = `<p>${esc(question)}</p>
      <button type="button" class="btn-small danger">${esc(yesLabel)}</button>
      <button type="button" class="btn-small">Cancel</button>`;
    const [yes, cancel] = box.querySelectorAll("button");
    const close = () => {
      box.replaceWith(button);
      button.focus();
    };
    cancel.addEventListener("click", close);
    box.addEventListener("keydown", (e) => { if (e.key === "Escape") close(); });
    yes.addEventListener("click", async () => {
      yes.disabled = cancel.disabled = true;
      await action(close);
    });
    button.replaceWith(box);
    cancel.focus();
  });
}

// Disable the form while it's working (label = button text), or restore it (null).
function setBusy(form, label) {
  const button = form.querySelector("button[type=submit]");
  button.dataset.label ??= button.textContent;
  button.disabled = Boolean(label);
  button.textContent = label || button.dataset.label;
  form.setAttribute("aria-busy", String(Boolean(label)));
}

// ---------- Data ----------

async function loadTeams() {
  const rows = await api("teams?select=id,abbreviation,name,full_name");
  return Object.fromEntries(rows.map((t) => [t.id, t]));
}

// Each team's wins and losses in one season: team_id -> { wins, losses }. Null if
// they can't load: records are extra, so picks must still work without them.
async function loadRecords(season) {
  try {
    const rows = await api(`team_records?select=team_id,wins,losses&season=eq.${season}`);
    return Object.fromEntries(rows.map((r) => [r.team_id, r]));
  } catch {
    return null;
  }
}

// One league's weeks. If the league didn't load, the first league's.
async function loadWeeks(league) {
  const weeks = await api("weeks?select=id,league_id,season,week_num,start_date,end_date,is_test" +
    `${league ? `&league_id=eq.${league.league_id}` : ""}&order=start_date.asc,id.asc`);
  const leagueId = league ? league.league_id : Math.min(...weeks.map((w) => w.league_id));
  return weeks.filter((w) => w.league_id === leagueId);
}

async function loadSlateGames(weekId) {
  const links = await api(`slate_games?select=game_id&week_id=eq.${weekId}`);
  if (!links.length) return [];
  const ids = links.map((l) => l.game_id).join(",");
  return api(`games?id=in.(${ids})&order=tipoff_utc.asc,id.asc`);
}

// The newest real week, for startsNote(). Undefined before a league's first slate.
async function loadLatestWeek(leagueId) {
  const [latest] = await api("weeks?select=week_num,start_date,end_date,slate_generated_at" +
    `&league_id=eq.${leagueId}&is_test=eq.false&order=start_date.desc&limit=1`);
  return latest;
}

// When a changed league setting starts to count.
function startsNote(latest) {
  const today = todayPT();
  const thisWeekIsSet = latest?.slate_generated_at && latest.start_date <= today && today <= latest.end_date;
  if (!latest) return "This league's first games are picked on a Monday.";
  if (!thisWeekIsSet) return "A change applies to the next slate that's picked. Slates already posted don't change.";
  const monday = new Date(`${latest.end_date}T12:00:00`);
  monday.setDate(monday.getDate() + 1);
  const day = monday.toLocaleDateString("en-US", { month: "short", day: "numeric" });
  return `Week ${latest.week_num}'s games are already set. A change starts with Week ${latest.week_num + 1}, picked Monday, ${day}.`;
}

async function loadPlayers(leagueId) {
  return api(`players_public?select=id,display_name&league_id=eq.${leagueId}&order=display_name.asc`);
}

// ---------- Dates & weeks ----------

function todayPT() {
  return new Intl.DateTimeFormat("en-CA", { timeZone: TZ }).format(new Date()); // YYYY-MM-DD
}

// Latest week that has started; before any has started, the first one.
function currentWeek(weeks) {
  const today = todayPT();
  const started = weeks.filter((w) => w.start_date <= today);
  return started[started.length - 1] || weeks[0] || null;
}

function weekLabel(w) {
  const fmt = (d) => new Date(`${d}T12:00:00`).toLocaleDateString("en-US", { month: "short", day: "numeric" });
  return `${w.is_test ? "Test week" : "Week"} ${w.week_num} · ${fmt(w.start_date)}–${fmt(w.end_date)}`;
}

function tipoffLabel(game) {
  if (!game.tipoff_utc) return "Time TBD";
  return new Date(game.tipoff_utc).toLocaleString("en-US", {
    weekday: "short", month: "short", day: "numeric", hour: "numeric", minute: "2-digit",
  });
}

// ---------- Game state ----------

function isLocked(game) {
  return !game.tipoff_utc || Date.now() >= Date.parse(game.tipoff_utc) || game.status !== "scheduled";
}

function winnerId(game) {
  if (game.status !== "final") return null;
  return game.home_score > game.away_score ? game.home_team_id : game.away_team_id;
}

function statusLabel(game) {
  if (game.status === "final") return "Final";
  if (game.status === "postponed") return "Postponed — no points";
  if (game.status === "in_progress") return "Live · locked";
  return isLocked(game) ? "Locked" : "Open";
}

// ---------- Rendering helpers ----------

function esc(s) {
  return String(s ?? "").replace(/[&<>"']/g, (c) =>
    ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
}

function showNotice(el, html, isError = false) {
  el.innerHTML = `<div class="notice${isError ? " error" : ""}">${html}</div>`;
}

function rankRows(rows) {
  // Standard competition ranking: 1, 2, 2, 4.
  let rank = 0;
  return rows.map((r, i) => {
    if (i === 0 || r.points !== rows[i - 1].points) rank = i + 1;
    return { ...r, rank };
  });
}
