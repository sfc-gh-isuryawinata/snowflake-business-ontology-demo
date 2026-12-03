import { FormEvent, useState } from "react";
import { useMutation } from "@tanstack/react-query";
import ReactMarkdown from "react-markdown";
import remarkGfm from "remark-gfm";
import { ArmResult, ask } from "./api";

// Questions chosen to expose what semantic views alone can't settle.
const PRESETS: { question: string; why: string }[] = [
  { question: "What was our revenue last quarter?", why: "Three teams, three definitions of revenue" },
  { question: "How many active customers do we have?", why: "90 days, 12 months or 30-day engagement?" },
  { question: "What is our official reported revenue for the last 12 months?", why: "Which definition is authoritative" },
  { question: "What drives Finance revenue down?", why: "Needs relationships between concepts" },
  { question: "What is recognized revenue by acquisition channel?", why: "Crosses Finance and Marketing; no single view covers it" },
  { question: "What does 'revenue' mean here?", why: "Definitions, not numbers" },
];

const ARMS: { id: ArmResult["id"]; label: string; blurb: string }[] = [
  { id: "sv", label: "Semantic Views only", blurb: "Tools: 3 Cortex Analyst tools, one per department semantic view" },
  { id: "bon", label: "Ontology + Semantic Views", blurb: "Tools: ontology search + SQL. No Analyst tool: the governed term's link picks the semantic view, queried via SEMANTIC_VIEW()" },
  { id: "sense", label: "Cortex Sense + Ontology + SVs", blurb: "Tools: Cortex Sense + ontology search. The semantic views are in the Sense context's scope, not attached as tools" },
];

const ONTOLOGY_TOOLS = new Set(["business_ontology"]);

function seconds(ms: number) {
  return `${(ms / 1000).toFixed(1)}s`;
}

function Trace({ result }: { result: ArmResult }) {
  if (result.steps.length === 0) return <p className="muted">No tool calls.</p>;
  return (
    <ol className="trace">
      {result.steps.map((s, i) => (
        <li key={i} className={s.status && s.status !== "success" ? "failed" : undefined}>
          <span className={`tool ${ONTOLOGY_TOOLS.has(s.tool) ? "tool-ontology" : ""}`}>{s.tool}</span>
          <code className="input">{s.input}</code>
          {s.sql && <pre className="sql">{s.sql}</pre>}
          {s.status && s.status !== "success" && <span className="status">{s.status}</span>}
        </li>
      ))}
    </ol>
  );
}

function Column({ arm, result, pending }: { arm: (typeof ARMS)[number]; result?: ArmResult; pending: boolean }) {
  const usedOntology = result?.steps.some((s) => ONTOLOGY_TOOLS.has(s.tool)) ?? false;
  return (
    <section className={`column arm-${arm.id}`} aria-busy={pending} aria-labelledby={`h-${arm.id}`}>
      <header>
        <h2 id={`h-${arm.id}`}>{arm.label}</h2>
        <p className="muted">{arm.blurb}</p>
      </header>
      {pending && <div className="skeleton" role="status">Agent is working…</div>}
      {!pending && !result && <p className="muted">Ask a question to compare.</p>}
      {result && !pending && (
        <>
          <div className="badges">
            {result.definitions.length > 0 ? (
              result.definitions.map((d) => (
                <span key={d} className="badge governed" title="Governed definition named in the answer">
                  {d}
                </span>
              ))
            ) : (
              <span className="badge ungoverned" title="The answer names no governed definition">
                no governed definition named
              </span>
            )}
            {usedOntology && <span className="badge info">searched ontology</span>}
            <span className="badge neutral">{seconds(result.latency_ms)}</span>
          </div>
          {result.error && (
            <div className="error" role="alert">
              {result.error}
            </div>
          )}
          {result.warnings.map((w, i) => (
            <div key={i} className="warning">
              {w}
            </div>
          ))}
          {/* Agent text is rendered as markdown without raw HTML, so it can't inject markup. */}
          <div className="answer">
            <ReactMarkdown remarkPlugins={[remarkGfm]} skipHtml>
              {result.answer || "_No answer text returned._"}
            </ReactMarkdown>
          </div>
          <details>
            <summary>Tool trace ({result.steps.length})</summary>
            <Trace result={result} />
          </details>
        </>
      )}
    </section>
  );
}

function Verdict({ results }: { results: ArmResult[] }) {
  const named = results.filter((r) => r.definitions.length > 0).map((r) => r.label);
  const silent = results.filter((r) => !r.error && r.definitions.length === 0).map((r) => r.label);
  return (
    <aside className="verdict" aria-live="polite">
      <strong>Which definition did each arm use?</strong>{" "}
      {named.length > 0 && <span>Named a governed definition: {named.join(", ")}. </span>}
      {silent.length > 0 && <span className="warn">Did not say which definition: {silent.join(", ")}.</span>}
    </aside>
  );
}

export default function App() {
  const [question, setQuestion] = useState(PRESETS[0].question);
  const mutation = useMutation({ mutationFn: ask });
  const results = mutation.data?.results ?? [];

  function submit(e: FormEvent) {
    e.preventDefault();
    if (question.trim().length >= 3) mutation.mutate(question.trim());
  }

  return (
    <main>
      <header className="page-header">
        <h1>One question, three groundings</h1>
        <p className="muted">
          Same model, same data. Sales, Finance and Marketing each define <em>revenue</em> and <em>active customer</em>{" "}
          differently. See what each grounding does with that.
        </p>
      </header>

      <form onSubmit={submit} className="ask">
        <label htmlFor="q" className="visually-hidden">
          Question
        </label>
        <input id="q" value={question} onChange={(e) => setQuestion(e.target.value)} maxLength={500} />
        <button type="submit" disabled={mutation.isPending}>
          {mutation.isPending ? "Running…" : "Ask all three"}
        </button>
      </form>

      <div className="presets" role="group" aria-label="Preset questions">
        {PRESETS.map((p) => (
          <button
            key={p.question}
            type="button"
            title={p.why}
            disabled={mutation.isPending}
            onClick={() => {
              setQuestion(p.question);
              mutation.mutate(p.question);
            }}
          >
            {p.question}
          </button>
        ))}
      </div>

      {mutation.isError && (
        <div className="error" role="alert">
          {(mutation.error as Error).message}
        </div>
      )}
      {results.length > 0 && !mutation.isPending && <Verdict results={results} />}

      <div className="grid">
        {ARMS.map((arm) => (
          <Column key={arm.id} arm={arm} pending={mutation.isPending} result={results.find((r) => r.id === arm.id)} />
        ))}
      </div>
    </main>
  );
}
