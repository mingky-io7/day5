import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

// data.content 중 아직 임베딩이 없는 행만 Gemini로 임베딩해서 저장한다.
// (이미 임베딩된 행은 건너뛰므로 여러 번 호출해도 Gemini 비용이 다시 들지 않음)
const MODEL = "gemini-embedding-001";
const DIMENSIONS = 768; // data.embedding = vector(768)

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });

Deno.serve(async () => {
  const apiKey = Deno.env.get("GEMINI_API_KEY") ?? Deno.env.get("Gemini API Key");
  if (!apiKey) {
    // 키 이름이 다를 경우를 위해 후보 이름만 알려준다 (값은 절대 노출하지 않음)
    const candidates = Object.keys(Deno.env.toObject()).filter((k) => /GEMINI|GOOGLE|GENAI/i.test(k));
    return json({ error: "GEMINI_API_KEY secret not found", candidate_secret_names: candidates }, 500);
  }

  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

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
      headers: { "Content-Type": "application/json", "x-goog-api-key": apiKey.trim() },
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
    const { error } = await sb
      .from("data")
      .update({ embedding: JSON.stringify(embeddings[i].values) })
      .eq("id", todo[i].id);
    if (error) failed.push({ id: todo[i].id, error: error.message });
  }

  return json({
    embedded: todo.length - failed.length,
    dimensions: embeddings[0]?.values.length,
    ids: todo.map((r) => r.id),
    failed,
  });
});
