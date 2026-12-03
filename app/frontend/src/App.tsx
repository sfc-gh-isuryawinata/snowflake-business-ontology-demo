import { FormEvent, useState } from "react";
import { useMutation } from "@tanstack/react-query";
import ReactMarkdown from "react-markdown";
import remarkGfm from "remark-gfm";
import { ArmResult, ask } from "./api";

type Preset = { question: string; why: string };

// Grouped by the least grounding a question needs to be answered correctly.
const GROUPS: { id: ArmResult["id"]; title: string; note: string; presets: Preset[] }[] = [
  {
    id: "sv",
    title: "Semantic views are enough",
    note: "One department, named explicitly: one view answers it. All three columns should agree.",
    presets: [
      { question: "What was Sales revenue by product category last quarter?", why: "Only SALES_SV has category; the department is named" },
      { question: "What were Finance refunds by month over the last 6 months?", why: "A metric that exists only in FINANCE_SV" },
      { question: "How many Marketing active customers do we have, by channel?", why: "Marketing's own engagement definition and dimension" },
      { question: "What is Sales revenue by country for the last 12 months?", why: "Single view, single definition" },
    ],
  },
  {
    id: "bon",
    title: "Benefits from Business Ontology",
    note: "Ambiguous terms or concepts that span views: governed definitions and relationships decide.",
    presets: [
      { question: "What was our revenue last quarter?", why: "Three teams, three definitions of revenue" },
      { question: "What is recognized revenue by acquisition channel?", why: "Finance formula, joined to channel via Lead and Customer" },
      { question: "Which campaigns drove the most returns?", why: "Walks Campaign → Lead → Customer → Order → Return" },
      { question: "How many of our engaged audience actually pay?", why: "Marketing counts leads, incl. non-buyers; the unit is Lead" },
      { question: "Why does Sales revenue differ from Finance revenue by segment?", why: "Explained by exclusions: discounts, unshipped orders, refunds" },
      { question: "What is revenue by product category?", why: "Flags that no governed refund-allocation rule exists" },
    ],
  },
  {
    id: "sense",
    title: "Benefits from Cortex Sense",
    note: "Needs tables, columns or joins outside every semantic view, or all definitions at once.",
    presets: [
      { question: "Show revenue for the last 12 months under the Sales, Finance and Marketing definitions side by side, and explain the gaps.", why: "Computes every definition in one answer" },
      { question: "What is the average number of days between order date and ship date, by country?", why: "Ship lag is in the orders table, not in any view" },
      { question: "How many orders have been in PLACED status for more than 14 days?", why: "Order status by age is not a view metric" },
      { question: "Which products have the highest return rate?", why: "Joins order lines to Finance returns; no view does" },
      { question: "How many leads did each campaign generate, and how many became customers?", why: "The leads table is outside every view" },
    ],
  },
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
  const [question, setQuestion] = useState(GROUPS[1].presets[0].question);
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

      <div className="groups">
        {GROUPS.map((g) => (
          <section key={g.id} className={`group group-${g.id}`} aria-labelledby={`g-${g.id}`}>
            <h3 id={`g-${g.id}`}>{g.title}</h3>
            <p className="group-note">{g.note}</p>
            <div className="presets" role="group" aria-label={g.title}>
              {g.presets.map((p) => (
                <button
                  key={p.question}
                  type="button"
                  disabled={mutation.isPending}
                  aria-pressed={question === p.question}
                  onClick={() => {
                    setQuestion(p.question);
                    mutation.mutate(p.question);
                  }}
                >
                  <span className="q">{p.question}</span>
                  <span className="why">{p.why}</span>
                </button>
              ))}
            </div>
          </section>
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
