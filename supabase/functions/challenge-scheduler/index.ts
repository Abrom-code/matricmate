// supabase/functions/challenge-scheduler/index.ts
// Cron job edge function: flips scheduled -> live at starts_at, and live -> closed at ends_at.
// - Challenge LIVE: sends Firebase FCM push to student devices (NO Supabase notification table insert).
// - Challenge CLOSED: flips status only (NO Supabase notification table insert, NO FCM push).

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_ROLE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
const FCM_PROJECT_ID = Deno.env.get("FCM_PROJECT_ID") ?? "matricmate-a1bf6";

function getSupabaseClient() {
  return createClient(SUPABASE_URL, SERVICE_ROLE_KEY);
}

// ── Google OAuth2 Token for FCM (RS256 JWT Flow) ──────────────────────────────

function base64urlEncode(bytes: Uint8Array): string {
  let binary = "";
  for (let i = 0; i < bytes.length; i++) {
    binary += String.fromCharCode(bytes[i]);
  }
  return btoa(binary)
    .replace(/=+$/, "")
    .replace(/\+/g, "-")
    .replace(/\//g, "_");
}

function encodeJsonBase64url(obj: unknown): string {
  return base64urlEncode(new TextEncoder().encode(JSON.stringify(obj)));
}

function pemToArrayBuffer(pem: string): ArrayBuffer {
  const b64 = pem
    .replace(/-----BEGIN[ A-Z0-9_-]+-----/g, "")
    .replace(/-----END[ A-Z0-9_-]+-----/g, "")
    .replace(/\\n/g, "")
    .replace(/\r/g, "")
    .replace(/\n/g, "")
    .replace(/\s/g, "");
  const raw = atob(b64);
  const buf = new ArrayBuffer(raw.length);
  const view = new Uint8Array(buf);
  for (let i = 0; i < raw.length; i++) view[i] = raw.charCodeAt(i);
  return buf;
}

function parseJsonLenient(raw: string): any {
  const s = raw.trim();
  try {
    return JSON.parse(s);
  } catch (_) {}

  if (s.startsWith('"') && s.endsWith('"')) {
    try {
      return JSON.parse(JSON.parse(s));
    } catch (_) {}
  }

  if (!s.startsWith("{") && !s.startsWith("[")) {
    try {
      const decoded = atob(s);
      return JSON.parse(decoded);
    } catch (_) {}
  }

  try {
    const fixed = s
      .replace(/([{,]\s*)([a-zA-Z0-9_]+)\s*:/g, '$1"$2":')
      .replace(/'/g, '"');
    return JSON.parse(fixed);
  } catch (_) {}

  throw new Error(`SyntaxError parsing JSON (len: ${s.length})`);
}

let cachedAccessToken: { token: string; expiresAt: number } | null = null;

async function getAccessToken(): Promise<string | null> {
  const now = Math.floor(Date.now() / 1000);
  if (cachedAccessToken && cachedAccessToken.expiresAt > now + 60) {
    return cachedAccessToken.token;
  }

  const rawSa = Deno.env.get("FCM_SERVICE_ACCOUNT_JSON");
  if (!rawSa) {
    console.warn("FCM_SERVICE_ACCOUNT_JSON is not set in Supabase secrets");
    return null;
  }

  let serviceAccount: { client_email?: string; private_key?: string };
  try {
    serviceAccount = parseJsonLenient(rawSa);
  } catch (err) {
    console.error("Failed to parse FCM_SERVICE_ACCOUNT_JSON:", err);
    return null;
  }

  if (!serviceAccount.client_email || !serviceAccount.private_key) {
    console.error("FCM_SERVICE_ACCOUNT_JSON is missing client_email or private_key");
    return null;
  }

  try {
    const header = { alg: "RS256", typ: "JWT" };
    const claim = {
      iss: serviceAccount.client_email,
      scope: "https://www.googleapis.com/auth/firebase.messaging",
      aud: "https://oauth2.googleapis.com/token",
      exp: now + 3600,
      iat: now,
    };

    const unsigned = `${encodeJsonBase64url(header)}.${encodeJsonBase64url(claim)}`;
    const keyBuffer = pemToArrayBuffer(serviceAccount.private_key);
    const key = await crypto.subtle.importKey(
      "pkcs8",
      keyBuffer,
      { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" },
      false,
      ["sign"],
    );

    const signature = await crypto.subtle.sign(
      "RSASSA-PKCS1-v1_5",
      key,
      new TextEncoder().encode(unsigned),
    );

    const jwt = `${unsigned}.${base64urlEncode(new Uint8Array(signature))}`;

    const res = await fetch("https://oauth2.googleapis.com/token", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({
        grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
        assertion: jwt,
      }),
    });

    if (!res.ok) {
      console.error(`Google OAuth2 token request failed [${res.status}]: ${await res.text()}`);
      return null;
    }

    const data = await res.json();
    if (!data.access_token) return null;

    cachedAccessToken = {
      token: data.access_token,
      expiresAt: now + (data.expires_in ?? 3600),
    };

    return data.access_token;
  } catch (err) {
    console.error("Scheduler FCM auth error:", err);
    return null;
  }
}

// ── Resolve audience string to a clean stream value ───────────────────────────
// Normalizes the challenge's `audience` column into "natural", "social", or null
// (meaning all students). Falls back to the subject's is_natural/is_common flags
// when the audience is ambiguous, empty, or defaulted to "both".

function resolveStream(
  audience: string | null | undefined,
  subject: { is_natural?: boolean; is_common?: boolean } | null,
): "natural" | "social" | null {
  const aud = (audience ?? "").toLowerCase().trim();

  // Explicit stream values stored in leaderboard_challenges.audience
  if (aud === "natural") return "natural";
  if (aud === "social") return "social";

  // "both", "all", "common", or empty → broadcast to everyone
  if (aud === "both" || aud === "all" || aud === "common" || aud === "") return null;

  // Fuzzy match for unexpected values like "Natural Science", "natural_science"
  if (aud.includes("nat")) return "natural";
  if (aud.includes("soc")) return "social";

  // Last resort: derive from the subject itself
  if (subject) {
    if (subject.is_common) return null;
    if (subject.is_natural === true) return "natural";
    if (subject.is_natural === false) return "social";
  }

  // Unknown → broadcast to all rather than silently dropping
  return null;
}

// ── Map resolved stream to FCM topic name ─────────────────────────────────────
// The Flutter client subscribes to these topics in FcmService._subscribeToStreamTopics():
//   "natural"   — all natural-science students
//   "social"    — all social-science students
//   "all_users" — every student regardless of stream

function streamToTopic(stream: "natural" | "social" | null): string {
  if (stream === "natural") return "natural";
  if (stream === "social") return "social";
  return "all_users";
}

// ── Send a single FCM message to a topic (1 HTTP request → all subscribers) ──

async function sendFcmToTopic(
  topic: string,
  data: Record<string, string>,
): Promise<{ ok: boolean; error?: string }> {
  try {
    const accessToken = await getAccessToken();
    if (!accessToken) {
      console.error("Scheduler FCM topic: cannot send, failed to get access token");
      return { ok: false, error: "FCM access token unavailable" };
    }

    console.log(`Scheduler FCM topic: sending to topic="${topic}"`);

    const res = await fetch(
      `https://fcm.googleapis.com/v1/projects/${FCM_PROJECT_ID}/messages:send`,
      {
        method: "POST",
        headers: {
          Authorization: `Bearer ${accessToken}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          message: {
            topic,
            data,
            android: {
              priority: "high",
            },
            apns: {
              headers: {
                "apns-priority": "10",
                "apns-push-type": "background",
              },
              payload: {
                aps: {
                  "content-available": 1,
                  sound: "default",
                },
              },
            },
          },
        }),
      },
    );

    if (!res.ok) {
      const errText = await res.text();
      console.error(`Scheduler FCM topic send failed [${res.status}]:`, errText);
      return { ok: false, error: errText };
    }

    console.log(`Scheduler FCM topic: successfully sent to topic="${topic}"`);
    return { ok: true };
  } catch (err) {
    console.error("Scheduler FCM topic error:", err);
    return { ok: false, error: String(err) };
  }
}

// ── Main Scheduler Entrypoint ─────────────────────────────────────────────────

Deno.serve(async (_req: Request) => {
  const supabase = getSupabaseClient();
  try {
    const now = new Date().toISOString();

    // 0. Expired scheduled challenges (ends_at <= now): flip directly to closed without notification/FCM
    await supabase
      .from("leaderboard_challenges")
      .update({ status: "closed" })
      .eq("status", "scheduled")
      .lte("ends_at", now);

    // 1. Flip scheduled -> live (Sends Firebase FCM push, NO Supabase notifications row inserted)
    const { data: newlyLive, error: liveErr } = await supabase
      .from("leaderboard_challenges")
      .update({ status: "live" })
      .eq("status", "scheduled")
      .lte("starts_at", now)
      .gt("ends_at", now)
      .select("id, title, audience, subject_id");

    if (liveErr) {
      console.error("Error flipping scheduled to live:", liveErr);
    } else if (newlyLive && newlyLive.length > 0) {
      console.log(`Flipped ${newlyLive.length} challenges to live`);

      for (const ch of newlyLive) {
        // Query subject with is_natural and is_common for proper stream resolution
        const { data: subject } = await supabase
          .from("subjects")
          .select("name, is_natural, is_common")
          .eq("id", ch.subject_id)
          .single();

        const subjName = subject?.name ?? "Subject";
        const notifTitle = "🔥 Challenge is LIVE!";
        const notifBody = `${ch.title} (${subjName}) is now open. Test your skills and compete for the leaderboard!`;

        // Normalize audience with subject fallback — fixes the natural stream bug
        const targetStream = resolveStream(ch.audience, subject);
        const topic = streamToTopic(targetStream);

        // Single FCM topic message: 1 HTTPS request delivers to ALL subscribed devices instantly
        // The Flutter app already subscribes to "natural", "social", and "all_users" topics
        // in FcmService._subscribeToStreamTopics() — no app update needed.
        await sendFcmToTopic(
          topic,
          {
            type: "challenge_live",
            challenge_id: String(ch.id),
            title: notifTitle,
            body: notifBody,
          },
        );
      }
    }

    // 2. Flip live -> closed (no notification inserted, no FCM sent)
    const { data: newlyClosed, error: closeErr } = await supabase
      .from("leaderboard_challenges")
      .update({ status: "closed" })
      .eq("status", "live")
      .lte("ends_at", now)
      .select("id, title, audience, subject_id");

    if (closeErr) {
      console.error("Error flipping live to closed:", closeErr);
    } else if (newlyClosed && newlyClosed.length > 0) {
      console.log(`Flipped ${newlyClosed.length} challenges to closed (no notification, no FCM)`);
    }

    // 3. Dispatch any due scheduled admin notifications via send-push
    let scheduledNotifsResult: Record<string, unknown> | null = null;
    try {
      const pushSecret = Deno.env.get("PUSH_WEBHOOK_SECRET") ?? "";
      const anonOrService =
        Deno.env.get("SUPABASE_ANON_KEY") || SERVICE_ROLE_KEY;
      const pushRes = await fetch(`${SUPABASE_URL}/functions/v1/send-push`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          ...(anonOrService ? { Authorization: `Bearer ${anonOrService}` } : {}),
          ...(pushSecret ? { "x-webhook-secret": pushSecret } : {}),
        },
        body: JSON.stringify({ event: "dispatch_scheduled" }),
        signal: AbortSignal.timeout(15000),
      });
      scheduledNotifsResult = await pushRes.json().catch(() => ({
        status: pushRes.status,
      }));
    } catch (schedErr: any) {
      console.warn("dispatch_scheduled call error:", schedErr?.message ?? schedErr);
    }

    return new Response(
      JSON.stringify({
        success: true,
        live_count: newlyLive?.length ?? 0,
        closed_count: newlyClosed?.length ?? 0,
        scheduled_notifications: scheduledNotifsResult,
      }),
      { headers: { "Content-Type": "application/json" } },
    );
  } catch (err: any) {
    console.error("Scheduler error:", err);
    return new Response(
      JSON.stringify({ error: err.message ?? String(err) }),
      { status: 500, headers: { "Content-Type": "application/json" } },
    );
  }
});
