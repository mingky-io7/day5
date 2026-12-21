import "jsr:@supabase/functions-js/edge-runtime.d.ts";
import { createClient } from "npm:@supabase/supabase-js@2";

// 회사규정 챗봇: 질문 임베딩 -> match_data로 관련 규정 검색 -> 그 규정만 근거로 Gemini 답변
const EMBED_MODEL = "gemini-embedding-001";
const CHAT_MODEL = "gemini-3.5-flash-lite";
const DIMENSIONS = 768;
const MATCH_COUNT = 4;
const MIN_SIMILARITY = 0.6; // 이보다 관련도가 낮은 규정은 근거로 쓰지 않음

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), { status, headers: { ...cors, "Content-Type": "application/json" } });

const SYSTEM_PROMPT = `당신은 회사 규정 안내 챗봇입니다.
- 반드시 아래 [참고 규정]에 적힌 내용만 근거로 한국어로 답하세요.
- 답변 끝에 근거가 된 규정명을 "(근거: 규정명)" 형식으로 적으세요.
- [참고 규정]에 답이 없으면 지어내지 말고 "등록된 회사 규정에서 관련 내용을 찾을 수 없습니다."라고 답하세요.
- 마크다운 기호(**, # 등) 없이 평문으로 간결하게 답하세요.`;

type Turn = { role: "user" | "assistant"; text: string };

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ error: "POST only" }, 405);

  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!);

  // 로그인한 사용자만 허용 (publishable/anon 키만으로는 호출 불가)
  const token = req.headers.get("Authorization")?.replace(/^Bearer\s+/i, "") ?? "";
  const { data: userData } = token ? await sb.auth.getUser(token) : { data: { user: null } };
  if (!userData?.user) return json({ error: "login required" }, 401);

  const apiKey = (Deno.env.get("GEMINI_API_KEY") ?? Deno.env.get("Gemini API Key"))?.trim();
  if (!apiKey) return json({ error: "Gemini API key secret not found" }, 500);

  let question = "";
  let history: Turn[] = [];
  try {
    const body = await req.json();
    question = String(body.question ?? "").trim().slice(0, 1000);
    if (Array.isArray(body.history)) {
      history = body.history
        .filter((t: Turn) => (t.role === "user" || t.role === "assistant") && typeof t.text === "string")
        .slice(-6)
        .map((t: Turn) => ({ role: t.role, text: t.text.slice(0, 2000) }));
    }
  } catch {
    return json({ error: "invalid JSON body" }, 400);
  }
  if (!question) return json({ error: "question is required" }, 400);

  const gemini = (path: string, body: unknown) =>
    fetch(`https://generativelanguage.googleapis.com/v1beta/models/${path}`, {
      method: "POST",
      headers: { "Content-Type": "application/json", "x-goog-api-key": apiKey },
      body: JSON.stringify(body),
    });

  // 1) 질문 임베딩 (후속 질문을 위해 직전 사용자 질문도 함께 반영)
  const lastUser = [...history].reverse().find((t) => t.role === "user")?.text ?? "";
  const searchText = lastUser ? `${lastUser}\n${question}` : question;
  const embRes = await gemini(`${EMBED_MODEL}:embedContent`, {
    model: `models/${EMBED_MODEL}`,
    content: { parts: [{ text: searchText }] },
    taskType: "RETRIEVAL_QUERY",
    outputDimensionality: DIMENSIONS,
  });
  if (!embRes.ok) return json({ error: `Gemini embed ${embRes.status}`, detail: await embRes.text() }, 502);
  const queryEmbedding: number[] = (await embRes.json()).embedding.values;

  // 2) 관련 규정 검색
  const { data: matches, error } = await sb.rpc("match_data", {
    query_embedding: JSON.stringify(queryEmbedding),
    match_count: MATCH_COUNT,
  });
  if (error) return json({ error: error.message }, 500);
  const sources = (matches ?? []).filter((m: { similarity: number }) => m.similarity >= MIN_SIMILARITY);

  const context = sources.length
    ? sources.map((s: any) => `[${s.category}] ${s.title}\n${s.content}`).join("\n\n")
    : "(관련 규정 없음)";

  // 3) 답변 생성
  const contents = [
    ...history.map((t) => ({ role: t.role === "assistant" ? "model" : "user", parts: [{ text: t.text }] })),
    { role: "user", parts: [{ text: `[참고 규정]\n${context}\n\n[질문]\n${question}` }] },
  ];
  const genRes = await gemini(`${CHAT_MODEL}:generateContent`, {
    systemInstruction: { parts: [{ text: SYSTEM_PROMPT }] },
    contents,
    generationConfig: { temperature: 0.2 },
  });
  if (!genRes.ok) return json({ error: `Gemini chat ${genRes.status}`, detail: await genRes.text() }, 502);
  const gen = await genRes.json();
  const answer =
    gen.candidates?.[0]?.content?.parts?.map((p: { text?: string }) => p.text ?? "").join("").trim() ||
    "답변을 생성하지 못했습니다.";

  return json({
    answer,
    sources: sources.map((s: any) => ({
      id: s.id,
      title: s.title,
      category: s.category,
      similarity: Math.round(s.similarity * 1000) / 1000,
    })),
  });
});
