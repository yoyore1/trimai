import { purchase } from "./receipt.ts";
import { questions } from "./questions.ts";
import { appleRoot, bundleID, longestQuestion, mostEach, mostTogether } from "./settings.ts";

/// Passes a question from the app to the AI service, so the key never leaves this server. It only answers people with a plan, only the two
/// questions the app asks, and only so many a day. Nothing that was said is written down or logged here.
const model = "openai/gpt-6.2-sol";

const reply = (status: number, body: unknown) => new Response(JSON.stringify(body), { status, headers: { "Content-Type": "application/json" } });
const secret = (name: string) => Deno.env.get(name) ?? "";

async function isWithinLimits(who: string): Promise<boolean> {
  const mark = new Uint8Array(await crypto.subtle.digest("SHA-256", new TextEncoder().encode(who)));
  const key = secret("SUPABASE_SERVICE_ROLE_KEY");
  const answer = await fetch(`${secret("SUPABASE_URL")}/rest/v1/rpc/count_pip_use`, {
    method: "POST", headers: { apikey: key, Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
    body: JSON.stringify({ person: [...mark].map((b) => b.toString(16).padStart(2, "0")).join(""), most_each: mostEach, most_together: mostTogether }),
  });
  return answer.ok && (await answer.json()) === true;
}

Deno.serve(async (request) => {
  const key = secret("OPENROUTER_API_KEY");
  if (request.method === "GET") return reply(200, { ready: key !== "" });
  if (request.method !== "POST") return reply(405, { problem: "method" });
  try {
    const asked = await request.json();
    const question = Object.hasOwn(questions, asked.kind) ? questions[asked.kind] : undefined;
    if (!question || typeof asked.question !== "string" || typeof asked.proof !== "string") return reply(400, { problem: "question" });
    if (asked.question.length > longestQuestion) return reply(413, { problem: "too long" });
    const plan = await purchase(asked.proof, bundleID, appleRoot);
    if (!plan) return reply(403, { problem: "no plan" });
    if (!key) return reply(503, { problem: "not ready" });
    if (!(await isWithinLimits(plan.originalTransactionId))) return reply(429, { problem: "limit" });

    const answer = await fetch("https://openrouter.ai/api/v1/chat/completions", {
      method: "POST", signal: AbortSignal.timeout(20_000),
      headers: { Authorization: `Bearer ${key}`, "Content-Type": "application/json" },
      body: JSON.stringify({
        model, max_tokens: question.longest,
        messages: [{ role: "system", content: question.rules }, { role: "user", content: asked.question }],
        response_format: { type: "json_schema", json_schema: { name: question.name, strict: true, schema: question.shape } },
        reasoning: { effort: "medium" },
        // Only hosts that don't keep the words for themselves or train on them.
        provider: { require_parameters: true, data_collection: "deny", max_price: { prompt: 2, completion: 10 } },
      }),
    });
    const found = await answer.json().catch(() => null);
    const choice = found?.choices?.[0];
    if (!answer.ok || choice?.finish_reason !== "stop" || typeof choice?.message?.content !== "string") {
      console.error("no answer", answer.status, found?.error?.code ?? choice?.finish_reason ?? "");
      return reply(502, { problem: "no answer" });
    }
    return reply(200, { answer: choice.message.content });
  } catch (error) {
    console.error("failed", error instanceof Error ? error.name : "");
    return reply(500, { problem: "failed" });
  }
});
