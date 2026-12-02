export type Step = {
  tool: string;
  type: string;
  input: string;
  status: string | null;
  sql: string | null;
};

export type ArmResult = {
  id: "sv" | "bon" | "sense";
  label: string;
  agent: string;
  answer: string;
  steps: Step[];
  warnings: string[];
  definitions: string[];
  error: string | null;
  latency_ms: number;
};

export type AskResponse = { question: string; results: ArmResult[] };

export async function ask(question: string): Promise<AskResponse> {
  const res = await fetch("/api/ask", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ question }),
  });
  if (!res.ok) throw new Error(`Request failed (${res.status}): ${await res.text()}`);
  return res.json();
}
