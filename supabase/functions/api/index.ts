// Free replacement for Cloud Functions. Runs on Supabase Edge Functions (Deno).
// Does three things for the Flutter app, after checking the caller's Firebase ID token:
//   1. sends push notifications (Firebase Cloud Messaging)
//   2. gives short-lived upload and download links for class documents (Supabase Storage)
//   3. deletes class documents
// Secret needed: FIREBASE_SERVICE_ACCOUNT (the service account JSON). Never commit it.
import { createClient } from "npm:@supabase/supabase-js@2.45.4";
import { createRemoteJWKSet, importPKCS8, jwtVerify, SignJWT } from "npm:jose@5.9.6";

const SA = JSON.parse(Deno.env.get("FIREBASE_SERVICE_ACCOUNT") ?? "{}");
const PROJECT: string = SA.project_id;
const BUCKET = "class-files";
const MAX_BYTES = 10 * 1024 * 1024;
const MIME = /^(application\/pdf|image\/png|image\/jpeg|text\/plain|application\/vnd\.openxmlformats-officedocument\.[a-z.]+)$/;

const JWKS = createRemoteJWKSet(new URL("https://www.googleapis.com/service_accounts/v1/jwk/securetoken@system.gserviceaccount.com"));
const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });

const json = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { "content-type": "application/json" } });

// ---------- Firebase auth and Google APIs ----------
async function caller(req: Request): Promise<{ uid: string; verified: boolean }> {
  const token = (req.headers.get("authorization") ?? "").replace(/^Bearer /i, "");
  const { payload } = await jwtVerify(token, JWKS, { issuer: `https://securetoken.google.com/${PROJECT}`, audience: PROJECT });
  return { uid: payload.sub as string, verified: payload.email_verified === true };
}

let cached: { token: string; exp: number } | null = null;
async function accessToken(): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  if (cached && cached.exp - 60 > now) return cached.token;
  const key = await importPKCS8(SA.private_key, "RS256");
  const assertion = await new SignJWT({ scope: "https://www.googleapis.com/auth/datastore https://www.googleapis.com/auth/firebase.messaging" })
    .setProtectedHeader({ alg: "RS256", typ: "JWT" })
    .setIssuer(SA.client_email).setSubject(SA.client_email)
    .setAudience("https://oauth2.googleapis.com/token")
    .setIssuedAt(now).setExpirationTime(now + 3600)
    .sign(key);
  const r = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "content-type": "application/x-www-form-urlencoded" },
    body: new URLSearchParams({ grant_type: "urn:ietf:params:oauth:grant-type:jwt-bearer", assertion }),
  });
  const j = await r.json();
  if (!r.ok) throw new Error("google token");
  cached = { token: j.access_token, exp: now + (j.expires_in ?? 3600) };
  return cached.token;
}

// ---------- Firestore REST (read only, plus stale token cleanup) ----------
const FS = () => `https://firestore.googleapis.com/v1/projects/${PROJECT}/databases/(default)/documents`;
// deno-lint-ignore no-explicit-any
type Any = any;
function val(v: Any): Any {
  if ("stringValue" in v) return v.stringValue;
  if ("integerValue" in v) return Number(v.integerValue);
  if ("doubleValue" in v) return v.doubleValue;
  if ("booleanValue" in v) return v.booleanValue;
  if ("timestampValue" in v) return v.timestampValue;
  if ("arrayValue" in v) return (v.arrayValue.values ?? []).map(val);
  if ("mapValue" in v) return fields(v.mapValue.fields ?? {});
  return null;
}
function fields(f: Record<string, Any>): Record<string, Any> {
  const o: Record<string, Any> = {};
  for (const k of Object.keys(f)) o[k] = val(f[k]);
  return o;
}
async function auth() { return { authorization: `Bearer ${await accessToken()}`, "content-type": "application/json" }; }
async function getDoc(path: string): Promise<Record<string, Any> | null> {
  const r = await fetch(`${FS()}/${path}`, { headers: await auth() });
  if (r.status === 404) return null;
  if (!r.ok) throw new Error("firestore");
  const d = await r.json();
  return { id: String(d.name).split("/").pop(), ...fields(d.fields ?? {}) };
}
async function listDocs(parent: string, collection: string, eq: [string, string][] = []): Promise<Record<string, Any>[]> {
  const where = eq.length
    ? { compositeFilter: { op: "AND", filters: eq.map(([f, v]) => ({ fieldFilter: { field: { fieldPath: f }, op: "EQUAL", value: { stringValue: v } } })) } }
    : undefined;
  const r = await fetch(`${FS()}/${parent}:runQuery`, {
    method: "POST",
    headers: await auth(),
    body: JSON.stringify({ structuredQuery: { from: [{ collectionId: collection }], where, limit: 500 } }),
  });
  if (!r.ok) throw new Error("firestore query");
  const rows = await r.json();
  return rows.filter((x: Any) => x.document).map((x: Any) => ({ id: String(x.document.name).split("/").pop(), ...fields(x.document.fields ?? {}) }));
}

// ---------- push ----------
type Kind = "join_request" | "join_approved" | "join_rejected" | "new_post";
type P = { classTitle: string; name: string; postTitle: string };
const TXT: Record<string, Record<Kind, (p: P) => [string, string]>> = {
  en: {
    join_request: (p) => ["New join request", `${p.name} asked to join ${p.classTitle}`],
    join_approved: (p) => ["You’re in", p.classTitle],
    join_rejected: (p) => ["Request not accepted", p.classTitle],
    new_post: (p) => [p.classTitle, p.postTitle],
  },
  fr: {
    join_request: (p) => ["Nouvelle demande", `${p.name} veut rejoindre ${p.classTitle}`],
    join_approved: (p) => ["Vous êtes inscrit", p.classTitle],
    join_rejected: (p) => ["Demande non acceptée", p.classTitle],
    new_post: (p) => [p.classTitle, p.postTitle],
  },
  ar: {
    join_request: (p) => ["طلب انضمام جديد", `${p.name} يطلب الانضمام إلى ${p.classTitle}`],
    join_approved: (p) => ["تم قبولك", p.classTitle],
    join_rejected: (p) => ["لم يتم قبول طلبك", p.classTitle],
    new_post: (p) => [p.classTitle, p.postTitle],
  },
};

async function push(uid: string, kind: Kind, classId: string, p: P): Promise<void> {
  const user = await getDoc(`users/${uid}`);
  if (!user) return;
  const lang = user.locale === "ar" || user.locale === "fr" ? user.locale : "en";
  const [title, body] = TXT[lang][kind](p);
  const tokens = await listDocs(`users/${uid}`, "tokens");
  for (const t of tokens) {
    const r = await fetch(`https://fcm.googleapis.com/v1/projects/${PROJECT}/messages:send`, {
      method: "POST",
      headers: await auth(),
      body: JSON.stringify({ message: { token: t.id, notification: { title, body }, data: { classId }, android: { priority: "HIGH" } } }),
    });
    if (r.status === 404) {
      await fetch(`${FS()}/users/${uid}/tokens/${encodeURIComponent(t.id)}`, { method: "DELETE", headers: await auth() });
    }
  }
}

// ---------- storage helpers ----------
const safeName = (n: string) => n.replace(/[^A-Za-z0-9._-]/g, "_").slice(-80);
async function listAll(prefix: string): Promise<string[]> {
  const { data } = await sb.storage.from(BUCKET).list(prefix, { limit: 1000 });
  const out: string[] = [];
  for (const e of data ?? []) {
    if (e.id) out.push(`${prefix}/${e.name}`);
    else out.push(...(await listAll(`${prefix}/${e.name}`)));
  }
  return out;
}

// ---------- handler ----------
Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "method" }, 405);
  try {
    const me = await caller(req);
    if (!me.verified) return json({ error: "verify email" }, 403);
    const b = await req.json();
    const classId = String(b.classId ?? "");
    if (!/^[A-Za-z0-9]{1,40}$/.test(classId)) return json({ error: "bad class" }, 400);
    const cls = await getDoc(`classes/${classId}`);
    if (!cls) return json({ error: "no class" }, 404);
    const isTutor = cls.tutorId === me.uid;

    switch (b.action) {
      case "notify_join": {
        const m = await getDoc(`classes/${classId}/members/${me.uid}`);
        if (!m || m.status !== "pending") return json({ error: "no request" }, 403);
        await push(cls.tutorId, "join_request", classId, { classTitle: cls.title, name: m.name, postTitle: "" });
        return json({ ok: true });
      }
      case "notify_decision": {
        if (!isTutor) return json({ error: "forbidden" }, 403);
        const m = await getDoc(`classes/${classId}/members/${String(b.memberUid)}`);
        if (!m || (m.status !== "approved" && m.status !== "rejected")) return json({ error: "no decision" }, 400);
        await push(m.uid, m.status === "approved" ? "join_approved" : "join_rejected", classId, { classTitle: cls.title, name: m.name, postTitle: "" });
        return json({ ok: true });
      }
      case "notify_post": {
        if (!isTutor) return json({ error: "forbidden" }, 403);
        const post = await getDoc(`classes/${classId}/posts/${String(b.postId)}`);
        if (!post || Date.now() - Date.parse(post.createdAt) > 10 * 60 * 1000) return json({ error: "stale" }, 400);
        const members = await listDocs(`classes/${classId}`, "members", [["status", "approved"]]);
        for (let i = 0; i < members.length; i += 10) {
          await Promise.all(members.slice(i, i + 10).map((m) => push(m.uid, "new_post", classId, { classTitle: cls.title, name: "", postTitle: post.title }).catch(() => undefined)));
        }
        return json({ ok: true });
      }
      case "upload_url": {
        if (!isTutor) return json({ error: "forbidden" }, 403);
        const size = Number(b.size);
        if (!(size > 0 && size <= MAX_BYTES) || !MIME.test(String(b.contentType))) return json({ error: "file not allowed" }, 400);
        const postId = String(b.postId ?? "");
        if (!/^[A-Za-z0-9]{1,40}$/.test(postId)) return json({ error: "bad post" }, 400);
        const path = `${classId}/${postId}/${safeName(String(b.fileName ?? "file"))}`;
        const { data, error } = await sb.storage.from(BUCKET).createSignedUploadUrl(path);
        if (error || !data) return json({ error: "storage" }, 500);
        return json({ url: data.signedUrl, path });
      }
      case "download_url": {
        const path = String(b.filePath ?? "");
        if (!path.startsWith(`${classId}/`) || path.includes("..")) return json({ error: "bad path" }, 400);
        let allowed = isTutor;
        if (!allowed) {
          const m = await getDoc(`classes/${classId}/members/${me.uid}`);
          allowed = !!m && m.status === "approved";
        }
        if (!allowed) return json({ error: "forbidden" }, 403);
        const { data, error } = await sb.storage.from(BUCKET).createSignedUrl(path, 300);
        if (error || !data) return json({ error: "storage" }, 500);
        return json({ url: data.signedUrl });
      }
      case "delete_files": {
        if (!isTutor) return json({ error: "forbidden" }, 403);
        const postId = b.postId ? String(b.postId) : "";
        if (postId && !/^[A-Za-z0-9]{1,40}$/.test(postId)) return json({ error: "bad post" }, 400);
        const files = await listAll(postId ? `${classId}/${postId}` : classId);
        if (files.length) await sb.storage.from(BUCKET).remove(files);
        return json({ ok: true, removed: files.length });
      }
      default:
        return json({ error: "unknown action" }, 400);
    }
  } catch (_e) {
    return json({ error: "failed" }, 400);
  }
});
