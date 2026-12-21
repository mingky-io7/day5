import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

// data.content 중 아직 임베딩이 없는 행만 Gemini로 임베딩해서 저장한다.
// (이미 임베딩된 행은 건너뛰므로 여러 번 호출해도 Gemini 비용이 다시 들지 않음)
//
// 호출 권한 (둘 중 하나):
//  1) 로그인한 사용자의 JWT (수동 실행용)
//  2) DB 트리거가 public.embed_requests 에 넣은 1회용 토큰 { "token": "<uuid>" }
//     -> 규정 content가 바뀌면 트리거가 pg_net으로 자동 호출한다.
const MODEL = "gemini-embedding-001";
const DIMENSIONS = 768; // data.embedding = vector(768)

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

Deno.serve(async (req) => {
  if (req.method !== "POST") return json({ error: "POST only" }, 405);

  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  // --- 호출 권한 확인 ---
  let authorized = false;
  let body: { token?: string } = {};
  try {
    body = await req.json();
  } catch {
    // 본문 없는 호출 허용 (JWT로 인증하는 경우)
  }
  if (typeof body.token === "string" && /^[0-9a-f-]{36}$/i.test(body.token)) {
    // 1회용 토큰: 사용과 동시에 삭제 (10분 지난 토큰은 무효)
    const { data } = await sb
      .from("embed_requests")
      .delete()
      .eq("token", body.token)
      .gte("created_at", new Date(Date.now() - 10 * 60 * 1000).toISOString())
      .select("token");
    authorized = !!data?.length;
  }
  if (!authorized) {
    const jwt = req.headers.get("Authorization")?.replace(/^Bearer\s+/i, "") ?? "";
    if (jwt) {
      const { data } = await sb.auth.getUser(jwt);
      authorized = !!data?.user;
    }
  }
  if (!authorized) return json({ error: "unauthorized" }, 401);

  // 오래된(사용되지 않은) 토큰 정리
  await sb.from("embed_requests").delete().lt("created_at", new Date(Date.now() - 10 * 60 * 1000).toISOString());

  const apiKey = (Deno.env.get("GEMINI_API_KEY") ?? Deno.env.get("Gemini API Key"))?.trim();
  if (!apiKey) return json({ error: "Gemini API key secret not found" }, 500);

  // --- 임베딩 ---
  const { data: rows, error } = await sb
    .from("data")
    .select("id, content")
    .is("embedding", null)
    .not("content", "is", null)
    .order("id");
  if (error) return json({ error: error.message }, 500);
  const todo = (rows ?? []).filter((r) => r.content.trim());
  if (!todo.length) return json({ embedded: 0, message: "nothing to embed" });

  const res = await fetch(
    `https://generativelanguage.googleapis.com/v1beta/models/${MODEL}:batchEmbedContents`,
    {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-goog-api-key": apiKey },
      body: JSON.stringify({
        requests: todo.map((r) => ({
          model: `models/${MODEL}`,
          content: { parts: [{ text: r.content }] },
          taskType: "RETRIEVAL_DOCUMENT",
          outputDimensionality: DIMENSIONS,
        })),
      }),
    },
  );
  if (!res.ok) return json({ error: `Gemini ${res.status}`, detail: await res.text() }, 502);
  const { embeddings } = await res.json();

  const failed: { id: number; error: string }[] = [];
  for (let i = 0; i < todo.length; i++) {
    // 임베딩하는 사이 content가 또 바뀌었으면 덮어쓰지 않음 (그 변경이 다시 트리거를 부름)
    const { data, error } = await sb
      .from("data")
      .update({ embedding: JSON.stringify(embeddings[i].values) })
      .eq("id", todo[i].id)
      .eq("content", todo[i].content)
      .select("id");
    if (error) failed.push({ id: todo[i].id, error: error.message });
    else if (!data?.length) failed.push({ id: todo[i].id, error: "content changed during embedding; skipped" });
  }

  return json({
    embedded: todo.length - failed.length,
    dimensions: embeddings[0]?.values.length,
    ids: todo.map((r) => r.id),
    failed,
  });
});
