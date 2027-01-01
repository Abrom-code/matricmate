// supabase/functions/send-push/index.ts
//
// Deploy with:
//   supabase functions deploy send-push --no-verify-jwt
//
// Secrets required (set via `supabase secrets set` or the dashboard):
//   FCM_SERVICE_ACCOUNT_JSON  — full JSON of the Firebase service account key
//   FCM_PROJECT_ID            — e.g. "matricmate-a1bf6"
//   SUPABASE_URL              — auto-provided by Supabase
//   SUPABASE_SERVICE_ROLE_KEY — auto-provided by Supabase
//   PUSH_WEBHOOK_SECRET       — shared secret required in the
//                               `x-webhook-secret` request header
//
// Events handled:
//   - "new_test": triggered when a new test/chapter/exam is added
//   - "payment_status": triggered when user payment status changes
//   - "announcement": free-form or challenge notifications from admin

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";
const SERVICE_ROLE_KEY =
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ||
  Deno.env.get("SUPABASE_ANON_KEY") ||
  "";
const FCM_PROJECT_ID = Deno.env.get("FCM_PROJECT_ID") ?? "matricmate-a1bf6";

const CORS_HEADERS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type, x-webhook-secret",
};

function getSupabaseClient() {
  return createClient(SUPABASE_URL, SERVICE_ROLE_KEY);
}

// ── Google OAuth2 Token for FCM HTTP v1 (RS256 JWT Flow) ──────────────────────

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

  // 1. Try direct JSON.parse
  try {
    return JSON.parse(s);
  } catch (_) {}

  // 2. Try unescaping outer quotes if double stringified
  if (s.startsWith('"') && s.endsWith('"')) {
    try {
      return JSON.parse(JSON.parse(s));
    } catch (_) {}
  }

  // 3. Try base64 decode if base64-encoded
  if (!s.startsWith("{") && !s.startsWith("[")) {
    try {
      const decoded = atob(s);
      return JSON.parse(decoded);
    } catch (_) {}
  }

  // 4. Try JS object literal evaluation
  try {
    const obj = (new Function(`return (${s})`))();
    if (obj && typeof obj === "object") return obj;
  } catch (_) {}

  // 5. Try fixing unquoted keys and single quotes
  try {
    const fixed = s
      .replace(/([{,]\s*)([a-zA-Z0-9_]+)\s*:/g, '$1"$2":')
      .replace(/'/g, '"');
    return JSON.parse(fixed);
  } catch (_) {}

  throw new Error(`SyntaxError parsing JSON (len: ${s.length}, start: "${s.slice(0, 40)}...")`);
}

let cachedAccessToken: { token: string; expiresAt: number } | null = null;
let lastFcmAuthError: string | null = null;

async function getAccessToken(): Promise<string | null> {
  const now = Math.floor(Date.now() / 1000);
  if (cachedAccessToken && cachedAccessToken.expiresAt > now + 60) {
    return cachedAccessToken.token;
  }

  const rawSa = Deno.env.get("FCM_SERVICE_ACCOUNT_JSON");
  if (!rawSa) {
    lastFcmAuthError = "FCM_SERVICE_ACCOUNT_JSON environment variable is not set in Supabase secrets";
    console.warn(lastFcmAuthError);
    return null;
  }

  let serviceAccount: { client_email?: string; private_key?: string };
  try {
    serviceAccount = parseJsonLenient(rawSa);
  } catch (err) {
    lastFcmAuthError = `Failed to parse FCM_SERVICE_ACCOUNT_JSON: ${err}`;
    console.error(lastFcmAuthError);
    return null;
  }

  if (!serviceAccount.client_email || !serviceAccount.private_key) {
    lastFcmAuthError = `FCM_SERVICE_ACCOUNT_JSON is missing client_email or private_key (keys found: ${Object.keys(serviceAccount || {}).join(", ")})`;
    console.error(lastFcmAuthError);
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

    const encodedSig = base64urlEncode(new Uint8Array(signature));
    const jwt = `${unsigned}.${encodedSig}`;

    const res = await fetch("https://oauth2.googleapis.com/token", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: new URLSearchParams({
        grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer",
        assertion: jwt,
      }),
    });

    if (!res.ok) {
      const errorBody = await res.text();
      lastFcmAuthError = `Google OAuth2 token request failed [${res.status}]: ${errorBody}`;
      console.error(lastFcmAuthError);
      return null;
    }

    const data = await res.json();
    if (!data.access_token) {
      lastFcmAuthError = `Google OAuth2 returned no access_token: ${JSON.stringify(data)}`;
      console.error(lastFcmAuthError);
      return null;
    }

    cachedAccessToken = {
      token: data.access_token,
      expiresAt: now + (data.expires_in ?? 3600),
    };

    return data.access_token;
  } catch (err) {
    lastFcmAuthError = `Exception generating FCM access token: ${err}`;
    console.error(lastFcmAuthError);
    return null;
  }
}

// ── FCM Delivery Helpers ──────────────────────────────────────────────────────

function sanitizeFcmData(data: Record<string, unknown> | null | undefined): Record<string, string> {
  const result: Record<string, string> = {};
  if (!data || typeof data !== "object") return result;

  for (const [key, value] of Object.entries(data)) {
    if (value != null) {
      result[key] = typeof value === "object" ? JSON.stringify(value) : String(value);
    }
  }
  return result;
}

async function sendFcmToToken(
  token: string,
  notification: { title: string; body: string },
  data: Record<string, string>,
) {
  const accessToken = await getAccessToken();
  if (!accessToken) {
    return { ok: false, error: "FCM authentication unavailable" };
  }

  // Data-only message: no "notification" field so the app has full control
  // over display. The Flutter background handler and foreground handler both
  // read title/body from data and show a local notification manually.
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
          token,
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
    console.error(`FCM token send failed [${res.status}]:`, errText);
    return { ok: false, status: res.status, error: errText };
  }
  return { ok: true };
}

async function sendFcmToTokens(
  tokens: string[],
  notification: { title: string; body: string },
  data: Record<string, string>,
) {
  if (tokens.length === 0) return { total: 0, sent: 0, failed: 0, errors: [] as string[] };

  const accessToken = await getAccessToken();
  if (!accessToken) {
    console.warn("sendFcmToTokens: FCM access token unavailable, skipping dispatch");
    return {
      total: tokens.length,
      sent: 0,
      failed: tokens.length,
      errors: [lastFcmAuthError || "FCM access token unavailable (check FCM_SERVICE_ACCOUNT_JSON)"],
    };
  }

  let sent = 0;
  let failed = 0;
  const errors: string[] = [];

  // Process in batches of 50 concurrent requests
  const batchSize = 50;
  for (let i = 0; i < tokens.length; i += batchSize) {
    const batch = tokens.slice(i, i + batchSize);
    await Promise.allSettled(
      batch.map((token) =>
        fetch(
          `https://fcm.googleapis.com/v1/projects/${FCM_PROJECT_ID}/messages:send`,
          {
            method: "POST",
            headers: {
              Authorization: `Bearer ${accessToken}`,
              "Content-Type": "application/json",
            },
            body: JSON.stringify({
              message: {
                token,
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
        ).then(async (res) => {
          if (!res.ok) {
            const errText = await res.text();
            console.error(`FCM token send failed [${res.status}] token=${token.slice(0, 15)}...:`, errText);
            if (errors.length < 5) {
              errors.push(`[${res.status}] ${errText}`);
            }
            failed++;
          } else {
            sent++;
          }
        }),
      ),
    );
  }

  console.log(`FCM batch send: ${sent}/${tokens.length} sent, ${failed} failed`);
  return { total: tokens.length, sent, failed, errors };
}

async function sendFcmToTopic(
  topic: string,
  data: Record<string, string>,
): Promise<{ ok: boolean; error?: string }> {
  const accessToken = await getAccessToken();
  if (!accessToken) {
    console.warn(`sendFcmToTopic: access token unavailable for topic ${topic}`);
    return { ok: false, error: "FCM authentication unavailable" };
  }

  try {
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
      const err = await res.text();
      console.error(`sendFcmToTopic [${res.status}] error:`, err);
      return { ok: false, error: err };
    }
    console.log(`sendFcmToTopic: broadcast successful for topic=${topic}`);
    return { ok: true };
  } catch (err: any) {
    console.error(`sendFcmToTopic exception:`, err);
    return { ok: false, error: String(err) };
  }
}

async function fetchTokensWithPaging(
  filterFn: (query: any) => any,
): Promise<string[]> {
  const supabase = getSupabaseClient();
  const allTokens = new Set<string>();
  const pageSize = 1000;
  let page = 0;
  let hasMore = true;

  while (hasMore) {
    let query = supabase
      .from("users")
      .select("fcm_token")
      .not("fcm_token", "is", null)
      .neq("fcm_token", "")
      .range(page * pageSize, (page + 1) * pageSize - 1);

    query = filterFn(query);

    const { data: users, error } = await query;
    if (error) {
      console.error("fetchTokensWithPaging error:", error);
      break;
    }

    if (!users || users.length === 0) {
      break;
    }

    for (const u of users) {
      const t = u.fcm_token?.trim();
      if (t) allTokens.add(t);
    }

    if (users.length < pageSize) {
      hasMore = false;
    } else {
      page++;
    }
  }

  return Array.from(allTokens);
}

async function sendFcmToStream(
  stream: string | null,
  notification: { title: string; body: string },
  data: Record<string, string>,
) {
  let cleanStream: "natural" | "social" | null = null;
  if (stream) {
    const s = stream.trim().toLowerCase();
    if (s === "natural" || s.startsWith("nat")) cleanStream = "natural";
    else if (s === "social" || s.startsWith("soc")) cleanStream = "social";
  }

  // 1. Instant Topic Broadcast
  const topicName = cleanStream === "natural"
    ? "natural"
    : (cleanStream === "social" ? "social" : "all_users");
  await sendFcmToTopic(topicName, data);

  // 2. Paginated Token Retrieval (bypasses PostgREST 1,000 row limit)
  const tokens = await fetchTokensWithPaging((query) => {
    if (cleanStream === "natural") {
      return query.or("stream.ilike.nat%,stream.is.null,stream.eq.''");
    } else if (cleanStream === "social") {
      return query.ilike("stream", "soc%");
    }
    return query;
  });

  console.log(`sendFcmToStream: stream=${stream ?? "all"} → ${tokens.length} token(s)`);
  return await sendFcmToTokens(tokens, notification, data);
}

async function sendFcmToStatus(
  status: string,
  notification: { title: string; body: string },
  data: Record<string, string>,
) {
  const normStatus = status.trim().toLowerCase();
  const nowIso = new Date().toISOString();

  // Paginated Token Retrieval (no 1,000 row cap cutoff)
  const tokens = await fetchTokensWithPaging((query) => {
    if (normStatus === "active") {
      return query
        .ilike("subscription_status", "active")
        .or(`subscription_expires_at.is.null,subscription_expires_at.gt.${nowIso}`);
    }
    if (normStatus === "inactive") {
      return query.or(
        `subscription_status.ilike.inactive,subscription_status.is.null,and(subscription_status.ilike.active,subscription_expires_at.lte.${nowIso})`,
      );
    }
    return query.ilike("subscription_status", normStatus);
  });

  console.log(`sendFcmToStatus: status=${normStatus} → ${tokens.length} token(s)`);
  return await sendFcmToTokens(tokens, notification, data);
}

// ── Event Handlers ────────────────────────────────────────────────────────────

function buildNewTestNotificationCopy(
  testType: string,
  subjectName: string,
  testTitle: string,
): { title: string; notifBody: string } {
  switch (testType) {
    case "chapter":
      return {
        title: "New chapter test",
        notifBody: `A new chapter test for ${subjectName} is now available`,
      };
    case "grade":
      return {
        title: "New grade test",
        notifBody: `A new grade test for ${subjectName} is now available`,
      };
    case "entrance":
      return {
        title: "New entrance exam",
        notifBody: `A new entrance exam for ${subjectName} is now available`,
      };
    case "model":
      return {
        title: "New model exam",
        notifBody: `A new model exam for ${subjectName} is now available`,
      };
    default:
      return {
        title: "New exam added",
        notifBody: `${testTitle || "A new exam"} is now available for ${subjectName}`,
      };
  }
}

interface NewTestBody {
  test_id: number;
  subject_id: number;
  test_type: string;
  title?: string;
  grade?: number | string;
  chapter_id?: number | string;
  chapter?: string;
  chapter_number?: number | string;
}

async function handleNewTest(body: NewTestBody) {
  if (!body.test_id || !body.subject_id) {
    console.error("handleNewTest: missing test_id or subject_id", body);
    return { ok: false, error: "missing test_id or subject_id" };
  }

  const supabase = getSupabaseClient();
  const { data: subject } = await supabase
    .from("subjects")
    .select("name, is_natural, is_common")
    .eq("id", body.subject_id)
    .single();

  if (!subject) {
    return { ok: false, error: `Subject ${body.subject_id} not found` };
  }

  // Derive stream target: non-common subjects use their stream directly.
  // For common subjects (e.g. Mathematics, SAT), honor explicit "(Natural)"
  // or "(Social)" stream tags in test_title before broadcasting to all users.
  let targetStream: "natural" | "social" | null = subject.is_common
    ? null
    : (subject.is_natural ? "natural" : "social");

  if (subject.is_common && body.title) {
    const hasNat = /\bnatural\b/i.test(body.title);
    const hasSoc = /\bsocial\b/i.test(body.title);
    if (hasNat && !hasSoc) {
      targetStream = "natural";
    } else if (hasSoc && !hasNat) {
      targetStream = "social";
    }
  }

  const { title, notifBody } = buildNewTestNotificationCopy(
    body.test_type,
    subject.name,
    body.title ?? "",
  );

  const payload: Record<string, string> = {
    test_type: body.test_type,
    test_id: String(body.test_id),
    subject_id: String(body.subject_id),
    subject: subject.name,
    ...(body.grade != null && { grade: String(body.grade) }),
    ...(body.chapter_id != null && { chapter_id: String(body.chapter_id) }),
    ...(body.chapter != null && { chapter: String(body.chapter) }),
    ...(body.chapter_number != null && { chapter_number: String(body.chapter_number) }),
  };

  const { data: inserted, error: insertError } = await supabase
    .from("notifications")
    .insert({
      user_id: null,
      title,
      body: notifBody,
      type: "new_content",
      target_stream: targetStream,
      payload,
      is_read: false,
    })
    .select("id")
    .single();

  if (insertError) {
    console.error("handleNewTest: insert failed", insertError);
  }

  const fcmResult = await sendFcmToStream(
    targetStream,
    { title, body: notifBody },
    {
      type: "new_content",
      title,
      body: notifBody,
      ...(inserted?.id != null ? { notification_id: String(inserted.id) } : {}),
      ...payload,
    },
  );

  return { ok: true, notification_id: inserted?.id ?? null, fcm: fcmResult };
}

function buildPaymentNotificationCopy(status: string): { title: string; notifBody: string } {
  switch (status.toLowerCase()) {
    case "active":
    case "approved":
      return {
        title: "Payment Approved! 🎉",
        notifBody: "Premium activated please refresh the app",
      };
    case "pending":
      return {
        title: "Payment Pending",
        notifBody: "Your payment is still being processed. We'll notify you once it's confirmed.",
      };
    case "rejected":
      return {
        title: "Payment Rejected",
        notifBody: "Your payment could not be processed. Please try again or contact support.",
      };
    case "inactive":
    case "revoked":
      return {
        title: "Subscription Inactive",
        notifBody: "Your premium subscription is no longer active. Renew to keep full access.",
      };
    default:
      return {
        title: "Payment Update",
        notifBody: `Your payment status has been updated to "${status}".`,
      };
  }
}

interface PaymentStatusBody {
  user_id: string;
  status: string;
  title?: string;
  body?: string;
  rejection_reason?: string;
}

async function handlePaymentStatus(body: PaymentStatusBody) {
  if (!body.user_id || !body.status) {
    return { ok: false, error: "missing user_id or status" };
  }

  // Do not send push notification when payment is rejected
  if (body.status.toLowerCase() === "rejected") {
    return { ok: true, skipped: true, reason: "Payment rejection notifications disabled" };
  }

  const supabase = getSupabaseClient();
  const { data: user } = await supabase
    .from("users")
    .select("fcm_token")
    .eq("id", body.user_id)
    .single();

  const defaults = buildPaymentNotificationCopy(body.status);
  const title = body.title?.trim() || defaults.title;
  const notifBody = body.body?.trim() || defaults.notifBody;

  const notifPayload: Record<string, unknown> = { status: body.status };
  if (body.rejection_reason?.trim()) {
    notifPayload.rejection_reason = body.rejection_reason.trim();
  }

  const { data: inserted, error: insertError } = await supabase
    .from("notifications")
    .insert({
      user_id: body.user_id,
      title,
      body: notifBody,
      type: "payment",
      target_stream: null,
      payload: notifPayload,
      is_read: false,
    })
    .select("id")
    .single();

  if (insertError) {
    console.error("handlePaymentStatus: insert failed", insertError);
  }

  let fcmResult = { total: 0, sent: 0, failed: 0 };
  if (user?.fcm_token) {
    const data: Record<string, string> = {
      type: "payment",
      user_id: body.user_id,
      status: body.status,
      notification_id: String(inserted?.id ?? ""),
      title,
      body: notifBody,
    };
    if (body.rejection_reason?.trim()) {
      data.rejection_reason = body.rejection_reason.trim();
    }
    const res = await sendFcmToToken(user.fcm_token, { title, body: notifBody }, data);
    fcmResult = { total: 1, sent: res.ok ? 1 : 0, failed: res.ok ? 0 : 1 };
  }

  return { ok: true, notification_id: inserted?.id ?? null, fcm: fcmResult };
}

interface AnnouncementBody {
  title: string;
  body?: string;
  message?: string;
  type?: string;
  audience?: string | { type: string; value?: string };
  target_stream?: string | null;
  target_status?: string | null;
  user_id?: string | null;
  payload?: Record<string, unknown> | null;
  created_by?: string | null;
  skip_db?: boolean;
  save_to_db?: boolean;
}

function buildFcmDataPayload(params: {
  notifType: string;
  insertedId?: number | string | null;
  targetStatus?: string | null;
  userId?: string | null;
  title: string;
  body: string;
  payload?: Record<string, unknown> | null;
}): Record<string, string> {
  const customData = sanitizeFcmData(params.payload);
  return {
    type: params.notifType,
    ...(params.insertedId != null ? { notification_id: String(params.insertedId) } : {}),
    ...(params.targetStatus ? { target_status: params.targetStatus } : {}),
    ...(params.userId ? { user_id: params.userId } : {}),
    title: params.title,
    body: params.body,
    ...customData,
  };
}

async function dispatchFcmByAudience(params: {
  audienceType: string;
  targetStream?: string | null;
  targetStatus?: string | null;
  userId?: string | null;
  title: string;
  body: string;
  data: Record<string, string>;
}): Promise<Record<string, unknown>> {
  try {
    if (params.audienceType === "user" && params.userId) {
      const supabase = getSupabaseClient();
      const { data: user } = await supabase
        .from("users")
        .select("fcm_token")
        .eq("id", params.userId)
        .single();
      const token = user?.fcm_token?.trim();
      if (!token) {
        return { total: 0, sent: 0, failed: 0 };
      }
      const res = await sendFcmToToken(
        token,
        { title: params.title, body: params.body },
        params.data,
      );
      return {
        total: 1,
        sent: res.ok ? 1 : 0,
        failed: res.ok ? 0 : 1,
        error: (res as any).error,
        status: (res as any).status,
      };
    }

    if (params.audienceType === "stream" && params.targetStream) {
      return await sendFcmToStream(
        params.targetStream,
        { title: params.title, body: params.body },
        params.data,
      );
    }

    if (params.audienceType === "status" && params.targetStatus) {
      return await sendFcmToStatus(
        params.targetStatus,
        { title: params.title, body: params.body },
        params.data,
      );
    }

    return await sendFcmToStream(
      null,
      { title: params.title, body: params.body },
      params.data,
    );
  } catch (e: any) {
    console.error("dispatchFcmByAudience error", e);
    return { total: 0, sent: 0, failed: 0, error: e.message ?? String(e) };
  }
}

async function handleAnnouncement(body: AnnouncementBody) {
  const title = body.title?.trim();
  const notifBody = (body.body || body.message || "").trim();

  if (!title || !notifBody) {
    console.error("handleAnnouncement: missing title or body", body);
    return { ok: false, error: "missing title or body" };
  }

  // Normalize audience
  let audienceType = "all";
  let targetStream: string | null = null;
  let targetStatus: string | null = null;
  let targetUserId: string | null = null;

  if (typeof body.audience === "object" && body.audience !== null) {
    audienceType = body.audience.type ?? "all";
    if (audienceType === "stream") targetStream = body.audience.value ?? null;
    if (audienceType === "status") targetStatus = body.audience.value ?? null;
    if (audienceType === "user") targetUserId = body.audience.value ?? null;
  } else if (typeof body.audience === "string") {
    const audStr = body.audience.trim().toLowerCase();
    if (audStr.startsWith("stream:")) {
      audienceType = "stream";
      targetStream = audStr.substring(7).trim();
    } else if (audStr.startsWith("status:")) {
      audienceType = "status";
      targetStatus = audStr.substring(7).trim();
    } else if (audStr.startsWith("user:")) {
      audienceType = "user";
      targetUserId = body.audience.substring(5).trim();
    } else {
      audienceType = audStr;
    }
  }

  // Override with direct fields if provided
  if (body.target_stream) targetStream = body.target_stream.trim().toLowerCase();
  if (body.target_status) targetStatus = body.target_status.trim().toLowerCase();
  if (body.user_id) targetUserId = body.user_id.trim();

  // Normalize stream & status
  if (targetStream) {
    const s = targetStream.trim().toLowerCase();
    if (s === "both" || s === "common" || s === "all" || s === "") {
      targetStream = null;
    } else if (s === "natural" || s.startsWith("nat")) {
      targetStream = "natural";
    } else if (s === "social" || s.startsWith("soc")) {
      targetStream = "social";
    }
  }
  if (targetStatus) {
    const st = targetStatus.trim().toLowerCase();
    targetStatus = (st === "all" || st === "both" || st === "") ? null : st;
  }

  if (audienceType === "status" && !targetStatus) {
    return { ok: false, error: "missing target_status for status audience" };
  }
  if (audienceType === "user" && !targetUserId) {
    return { ok: false, error: "missing user_id for user audience" };
  }

  const supabase = getSupabaseClient();
  const rowUserId: string | null =
    audienceType === "user" && targetUserId ? targetUserId : null;

  // Ensure notification type is valid for DB check constraint
  const allowedTypes = ["announcement", "payment", "new_content", "challenge"];
  const rawType = (body.type ?? "").trim().toLowerCase().replace(/[\s-]+/g, "_");
  const notifType = (rawType && allowedTypes.includes(rawType)) ? rawType : "announcement";

  const effectivePayload: Record<string, unknown> = {
    ...(body.payload && typeof body.payload === "object" ? body.payload : {}),
    ...(targetStatus ? { target_status: targetStatus } : {}),
  };

  const payloadType = String(effectivePayload.type || "").toLowerCase();

  // Challenge notifications must not be stored on Supabase — push FCM only
  const isChallenge =
    notifType === "challenge" ||
    rawType === "challenge" ||
    rawType === "challenge_round" ||
    payloadType === "challenge" ||
    payloadType === "challenge_round" ||
    payloadType === "challenge_live" ||
    payloadType === "challenge_closed";

  const shouldSkipDb =
    body.skip_db === true ||
    body.save_to_db === false ||
    isChallenge;

  // Defer FCM push if notification is scheduled for a future timestamp
  const scheduledAtRaw = (body as any).scheduled_at || (body.payload as any)?.scheduled_at;
  const scheduledAtMs = scheduledAtRaw ? Date.parse(String(scheduledAtRaw)) : NaN;
  const isFutureScheduled = !isNaN(scheduledAtMs) && scheduledAtMs > Date.now();
  const scheduledAtIso = isFutureScheduled ? new Date(scheduledAtMs).toISOString() : null;

  if (isFutureScheduled && shouldSkipDb) {
    return {
      ok: false,
      error: "Cannot schedule a future notification with skip_db=true",
    };
  }

  let insertedId: number | string | null = null;
  let dbSkipped = shouldSkipDb;
  let dbSkipReason: string | null = shouldSkipDb
    ? (isChallenge ? "challenge_fcm_only" : "skip_db_requested")
    : null;

  if (!shouldSkipDb) {
    const nowIso = new Date().toISOString();
    // Build insert payload
    const insertPayload: Record<string, unknown> = {
      user_id: rowUserId,
      title,
      body: notifBody,
      type: notifType,
      target_stream: targetStream,
      ...(targetStatus ? { target_status: targetStatus } : {}),
      ...(scheduledAtIso ? { scheduled_at: scheduledAtIso } : {}),
      fcm_dispatched_at: isFutureScheduled ? null : nowIso,
      payload: effectivePayload,
      is_read: false,
    };

    if (body.created_by != null && body.created_by.trim().length > 0) {
      insertPayload.created_by = body.created_by.trim();
    }

    // Save in notifications table with fallback if created_by FK fails
    let { data: inserted, error: insertError } = await supabase
      .from("notifications")
      .insert(insertPayload)
      .select("id")
      .single();

    if (insertError && insertPayload.created_by) {
      console.warn("Insert failed with created_by, retrying without created_by:", insertError);
      delete insertPayload.created_by;
      const retry = await supabase
        .from("notifications")
        .insert(insertPayload)
        .select("id")
        .single();
      inserted = retry.data;
      insertError = retry.error;
    }

    if (
      insertError &&
      !isFutureScheduled &&
      ((insertError.message ?? "").toLowerCase().includes("scheduled_at") ||
        (insertError.message ?? "").toLowerCase().includes("fcm_dispatched_at"))
    ) {
      console.warn("Retry immediate insert without scheduled_at/fcm_dispatched_at (migration pending)");
      delete insertPayload.scheduled_at;
      delete insertPayload.fcm_dispatched_at;
      const retryCols = await supabase
        .from("notifications")
        .insert(insertPayload)
        .select("id")
        .single();
      inserted = retryCols.data;
      insertError = retryCols.error;
    }

    if (insertError) {
      const errMsg = insertError.message ?? "";
      const missingTargetStatusCol =
        targetStatus != null &&
        errMsg.toLowerCase().includes("target_status");

      if (missingTargetStatusCol) {
        // Security guard: never insert a status-targeted notification as an
        // unprotected user_id=NULL broadcast when DB lacks target_status + RLS.
        console.warn(
          "handleAnnouncement: target_status column not found in public.notifications — skipping DB insert to prevent active users from accessing status-targeted broadcast. Deliver via FCM only until migration 0027_notifications_target_status.sql is run.",
        );
        dbSkipped = true;
        dbSkipReason = "target_status column not yet migrated on public.notifications";
      } else {
        console.error("handleAnnouncement: insert failed", insertError);
        return { ok: false, error: insertError.message };
      }
    } else {
      insertedId = inserted?.id ?? null;
    }
  } else {
    console.log(`handleAnnouncement: skipping Supabase notifications DB insert (isChallenge=${isChallenge}, skip_db=${body.skip_db})`);
  }

  // Build clean string-only FCM data payload
  // IMPORTANT: title and body MUST be in the data payload because the student
  // app's background handler reads from message.data['title'] / message.data['body']
  // (the notification field is not accessible in the background isolate on Android).
  const data = buildFcmDataPayload({
    notifType,
    insertedId,
    targetStatus,
    userId: rowUserId,
    title,
    body: notifBody,
    payload: effectivePayload,
  });

  if (isFutureScheduled) {
    console.log(`handleAnnouncement: Notification scheduled for future (${scheduledAtIso}), deferred FCM push.`);
    return {
      ok: true,
      notification_id: insertedId,
      scheduled: true,
      scheduled_at: scheduledAtIso,
      ...(dbSkipped ? { db_skipped: true, db_skip_reason: dbSkipReason } : {}),
    };
  }

  const fcmResult = await dispatchFcmByAudience({
    audienceType,
    targetStream,
    targetStatus,
    userId: rowUserId,
    title,
    body: notifBody,
    data,
  });

  return {
    ok: true,
    notification_id: insertedId,
    ...(dbSkipped ? { db_skipped: true, db_skip_reason: dbSkipReason } : {}),
    fcm: fcmResult,
  };
}

async function handleDispatchScheduled() {
  const supabase = getSupabaseClient();
  const nowIso = new Date().toISOString();

  const { data: dueRows, error } = await supabase
    .from("notifications")
    .select("id, user_id, title, body, type, target_stream, target_status, payload, scheduled_at")
    .not("scheduled_at", "is", null)
    .lte("scheduled_at", nowIso)
    .is("fcm_dispatched_at", null)
    .order("scheduled_at", { ascending: true })
    .limit(50);

  if (error) {
    const msg = (error.message ?? "").toLowerCase();
    if (msg.includes("scheduled_at") || msg.includes("fcm_dispatched_at")) {
      return { ok: true, dispatched: 0, skipped: true, reason: "migration_pending" };
    }
    console.error("handleDispatchScheduled: query failed", error);
    return { ok: false, error: error.message };
  }

  if (!dueRows || dueRows.length === 0) {
    return { ok: true, dispatched: 0 };
  }

  let dispatched = 0;
  const results: Array<{ id: number | string; fcm: Record<string, unknown> }> = [];

  for (const row of dueRows) {
    const dispatchTimestamp = new Date().toISOString();
    // Atomically claim row so overlapping cron ticks cannot double-send, and update
    // created_at to delivery time so delta sync & Inbox ordering surface it properly.
    const { data: claimed, error: claimErr } = await supabase
      .from("notifications")
      .update({
        fcm_dispatched_at: dispatchTimestamp,
        created_at: dispatchTimestamp,
      })
      .eq("id", row.id)
      .is("fcm_dispatched_at", null)
      .select("id")
      .maybeSingle();

    if (claimErr || !claimed) {
      continue;
    }

    const rowPayload =
      row.payload && typeof row.payload === "object"
        ? (row.payload as Record<string, unknown>)
        : {};
    const targetStatusRaw =
      (row.target_status ?? rowPayload.target_status)?.toString().trim().toLowerCase() ?? "";
    const targetStatus =
      targetStatusRaw && targetStatusRaw !== "all" && targetStatusRaw !== "both"
        ? targetStatusRaw
        : null;
    const targetStreamRaw = row.target_stream?.toString().trim().toLowerCase() ?? "";
    const targetStream =
      targetStreamRaw &&
      targetStreamRaw !== "all" &&
      targetStreamRaw !== "both" &&
      targetStreamRaw !== "common"
        ? targetStreamRaw
        : null;
    const targetUserId = row.user_id?.toString().trim() || null;

    let audienceType = "all";
    if (targetUserId) audienceType = "user";
    else if (targetStream) audienceType = "stream";
    else if (targetStatus) audienceType = "status";

    const notifType = row.type?.toString() || "announcement";
    const data = buildFcmDataPayload({
      notifType,
      insertedId: row.id,
      targetStatus,
      userId: targetUserId,
      title: row.title,
      body: row.body,
      payload: rowPayload,
    });

    const fcm = await dispatchFcmByAudience({
      audienceType,
      targetStream,
      targetStatus,
      userId: targetUserId,
      title: row.title,
      body: row.body,
      data,
    });

    dispatched++;
    results.push({ id: row.id, fcm });
  }

  console.log(`handleDispatchScheduled: dispatched ${dispatched} scheduled notification(s)`);
  return { ok: true, dispatched, results };
}

// ── Main Entrypoint ───────────────────────────────────────────────────────────

interface EventBody {
  event: string;
  [key: string]: unknown;
}

Deno.serve(async (req: Request) => {
  // CORS Preflight
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: CORS_HEADERS });
  }

  // Shared-secret check
  const webhookSecret = Deno.env.get("PUSH_WEBHOOK_SECRET");
  if (webhookSecret) {
    const providedSecret = req.headers.get("x-webhook-secret");
    if (providedSecret !== webhookSecret) {
      console.warn("send-push: unauthorized request (invalid or missing x-webhook-secret)");
      return new Response(JSON.stringify({ error: "unauthorized" }), {
        status: 401,
        headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
      });
    }
  }

  try {
    const body = (await req.json()) as EventBody;
    const event = body.event;

    switch (event) {
      case "new_test": {
        const result = await handleNewTest(body as unknown as NewTestBody);
        return new Response(JSON.stringify(result), {
          status: result.ok ? 200 : 400,
          headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
        });
      }

      case "payment_status": {
        const result = await handlePaymentStatus(body as unknown as PaymentStatusBody);
        return new Response(JSON.stringify(result), {
          status: result.ok ? 200 : 400,
          headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
        });
      }

      case "announcement": {
        const result = await handleAnnouncement(body as unknown as AnnouncementBody);
        return new Response(JSON.stringify(result), {
          status: result.ok ? 200 : 400,
          headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
        });
      }

      case "dispatch_scheduled": {
        const result = await handleDispatchScheduled();
        return new Response(JSON.stringify(result), {
          status: result.ok ? 200 : 400,
          headers: { ...CORS_HEADERS, "Content-Type": "application/json" },
        });
      }

      default:
        return new Response(
          JSON.stringify({ error: `unknown event: ${event}` }),
          { status: 400, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
        );
    }
  } catch (err: any) {
    console.error("send-push error:", err);
    return new Response(
      JSON.stringify({ error: err.message ?? String(err) }),
      { status: 500, headers: { ...CORS_HEADERS, "Content-Type": "application/json" } },
    );
  }
});
