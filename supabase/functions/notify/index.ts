// Vow "notify" function. Runs every 2 minutes on a schedule and sends:
//  1. Deadline reminders: about 1 hour before a vow's daily deadline, if you haven't checked in yet.
//  2. Seen alerts: when a mate marks your check-in as seen, or comments on it.
//
// Secrets it needs (Supabase > Edge Functions > Secrets):
//   VAPID_PUBLIC_KEY, VAPID_PRIVATE_KEY, VAPID_SUBJECT (e.g. mailto:you@example.com), CRON_SECRET
// SUPABASE_URL and the server key are provided by Supabase automatically.

import webpush from "npm:web-push@3.6.7";
import { createClient } from "npm:@supabase/supabase-js@2.45.4";

const env = (k: string) => Deno.env.get(k) ?? "";
webpush.setVapidDetails(env("VAPID_SUBJECT") || "mailto:admin@example.com", env("VAPID_PUBLIC_KEY"), env("VAPID_PRIVATE_KEY"));
// Server key: older projects provide SUPABASE_SERVICE_ROLE_KEY; newer ones provide SUPABASE_SECRET_KEYS (JSON)
function serverKey() {
  if (env("SUPABASE_SERVICE_ROLE_KEY")) return env("SUPABASE_SERVICE_ROLE_KEY");
  try { const k = JSON.parse(env("SUPABASE_SECRET_KEYS") || "{}"); return k.default ?? Object.values(k)[0] ?? ""; } catch { return ""; }
}
const db = createClient(env("SUPABASE_URL"), serverKey(), { auth: { persistSession: false } });

const REMIND_WITHIN_MIN = 60;

function localNow(tz: string) {
  const parts = new Intl.DateTimeFormat("en-CA", {
    timeZone: tz, year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hourCycle: "h23",
  }).formatToParts(new Date());
  const g = (t: string) => parts.find((p) => p.type === t)?.value ?? "0";
  return { date: `${g("year")}-${g("month")}-${g("day")}`, mins: +g("hour") * 60 + +g("minute") };
}
const addDays = (d: string, n: number) => { const x = new Date(d + "T00:00:00Z"); x.setUTCDate(x.getUTCDate() + n); return x.toISOString().slice(0, 10); };
const dayDiff = (a: string, b: string) => Math.round((Date.parse(b + "T00:00:00Z") - Date.parse(a + "T00:00:00Z")) / 864e5);
const fmtLeft = (m: number) => (m >= 60 ? "1 hour" : `${m} min`);

async function sendTo(userId: string, payload: Record<string, unknown>) {
  const { data: subs } = await db.from("push_subs").select("endpoint,p256dh,auth").eq("user_id", userId);
  let sent = 0;
  for (const s of subs ?? []) {
    try {
      await webpush.sendNotification({ endpoint: s.endpoint, keys: { p256dh: s.p256dh, auth: s.auth } }, JSON.stringify(payload), { TTL: 3600 });
      sent++;
    } catch (e) {
      const code = (e as { statusCode?: number }).statusCode;
      if (code === 404 || code === 410) await db.from("push_subs").delete().eq("endpoint", s.endpoint);
      else console.error("push failed", code, (e as Error).message);
    }
  }
  return sent;
}

async function deadlineReminders() {
  let n = 0;
  const { data: goals } = await db.from("goals").select("id,owner,title,days,deadline,tz,start_day").eq("closed", false).eq("ending", false);
  for (const g of goals ?? []) {
    const now = localNow(g.tz || "Australia/Perth");
    if (now.date < g.start_day || now.date > addDays(g.start_day, g.days - 1)) continue;
    const [h, m] = String(g.deadline).split(":").map(Number);
    const left = h * 60 + m - now.mins;
    if (left <= 0 || left > REMIND_WITHIN_MIN) continue;
    const { data: ci } = await db.from("checkins").select("id").eq("goal_id", g.id).eq("day", now.date).limit(1);
    if (ci && ci.length) continue;
    const { data: claimed } = await db.from("notif_log")
      .upsert({ goal_id: g.id, day: now.date, kind: "deadline" }, { onConflict: "goal_id,day,kind", ignoreDuplicates: true }).select();
    if (!claimed || !claimed.length) continue; // already reminded today
    n += await sendTo(g.owner, {
      title: `${fmtLeft(left)} left to check in`,
      body: `${g.title} · Day ${dayDiff(g.start_day, now.date) + 1}. Keep your word.`,
      tag: `deadline-${g.id}`,
      url: "./",
    });
  }
  return n;
}

async function reactionAlerts() {
  const since = new Date(Date.now() - 864e5).toISOString();
  const { data: pending } = await db.from("reactions").select("id").is("notified_at", null).gte("created_at", since).limit(200);
  if (!pending || !pending.length) return 0;
  // Claim them first so overlapping runs can't double-send
  const { data: rows } = await db.from("reactions").update({ notified_at: new Date().toISOString() })
    .in("id", pending.map((r) => r.id)).is("notified_at", null)
    .select("id,checkin_id,owner,author,author_name,kind,comment");
  const list = (rows ?? []).filter((r) => r.author !== r.owner);
  if (!list.length) return 0;
  const { data: cis } = await db.from("checkins").select("id,goal_id,day").in("id", [...new Set(list.map((r) => r.checkin_id))]);
  const { data: gs } = await db.from("goals").select("id,title,start_day").in("id", [...new Set((cis ?? []).map((c) => c.goal_id))]);
  let n = 0;
  for (const r of list) {
    const c = cis?.find((x) => x.id === r.checkin_id), g = gs?.find((x) => x.id === c?.goal_id);
    const where = g && c ? `${g.title} · Day ${dayDiff(g.start_day, c.day) + 1}` : "your check-in";
    const who = r.author_name || "A mate";
    n += await sendTo(r.owner, r.kind === "comment"
      ? { title: `${who} commented`, body: `“${String(r.comment).slice(0, 120)}” on ${where}`, url: "./" }
      : { title: `${who} saw your check-in`, body: where, tag: `seen-${r.checkin_id}`, url: "./" });
  }
  return n;
}

Deno.serve(async (req) => {
  if (!env("CRON_SECRET") || req.headers.get("x-cron-secret") !== env("CRON_SECRET")) {
    return new Response("Unauthorized", { status: 401 });
  }
  try {
    const reminders = await deadlineReminders();
    const reactions = await reactionAlerts();
    return Response.json({ ok: true, reminders, reactions });
  } catch (e) {
    console.error(e);
    return Response.json({ ok: false, error: String(e) }, { status: 500 });
  }
});
