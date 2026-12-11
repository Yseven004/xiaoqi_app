// Run beside the lockfile's installed dependencies. Only synthetic messages
// reach the local adapter. A deterministic reply stands in for its summarizer.
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { createInterface } from 'node:readline';
import { fileURLToPath } from 'node:url';

const adapter = fileURLToPath(new URL(
  '../../../xiaoqi_harness/genkit_server/context_compression/compress.mjs',
  import.meta.url,
));
const citation = 'pi://synthetic/book/chapter/42/anchor/Q';
const message = (role, text) => ({ role, content: [{ text }] });
const containsCitation = (messages) =>
  messages.some(({ content }) => JSON.stringify(content).includes(citation));

async function inspect(scenario, messages, summaryReply) {
  const child = spawn(process.execPath, [adapter], {
    stdio: ['pipe', 'pipe', 'inherit'],
    timeout: 60000,
    env: {
      PATH: process.env.PATH ?? '',
      ...(process.env.SystemRoot && { SystemRoot: process.env.SystemRoot }),
      GENKIT_ENV: 'prod',
    },
  });
  const closed = once(child, 'close');
  const output = createInterface({ input: child.stdout, crlfDelay: Infinity });
  let summaryHadCitation = null;
  let result;
  try {
    child.stdin.write(JSON.stringify({ messages }) + '\n');
    for await (const line of output) {
      const response = JSON.parse(line);
      if (response.type === 'summarize') {
        summaryHadCitation ||= response.prompt.includes(citation);
        child.stdin.write(JSON.stringify(summaryReply) + '\n');
      } else if (response.type === 'result') {
        result = response;
      } else {
        throw new Error('Local compression adapter returned an error');
      }
    }
    const [exitCode] = await closed;
    if (exitCode !== 0 || !result) throw new Error('No compression result');
    return {
      scenario,
      historyCount: result.history.length,
      modelCount: result.messages.length,
      citationInHistory: containsCitation(result.history),
      citationInSummaryInput: summaryHadCitation,
      citationInModelView: containsCitation(result.messages),
      lastTextLength: result.messages.at(-1)?.content[0]?.text?.length,
    };
  } finally {
    output.close();
    child.stdin.end();
    child.kill();
  }
}

const history = Array.from({ length: 22 }, (_, i) => {
  const marker = i === 0 ? citation : i === 21 ? 'latest-turn' : 'turn-' + i;
  return message(i % 2 === 0 ? 'user' : 'model', marker + ' x'.repeat(10000));
});
const toolHistory = [];
for (let i = 0; i < 5; i++) {
  const ref = 't' + i;
  const output = i === 0 ? 'X'.repeat(340000) + citation : 'ok';
  toolHistory.push(
    message('user', 'step ' + i),
    { role: 'model', content: [{ toolRequest: { ref, name: 'read', input: { i } } }] },
    { role: 'tool', content: [{ toolResponse: { ref, name: 'read', output } }] },
  );
}
toolHistory.push(message('user', 'latest-turn'));

const omitted = { text: 'Summary omitting the exact citation.' };
for (const [scenario, messages, reply] of [
  ['short', [message('user', citation)], omitted],
  ['summary-omits-reference', history, omitted],
  ['summary-fails', history, { error: true }],
  ['oversized-latest', [message('user', 'latest-turn ' + 'Z'.repeat(400000))], omitted],
  ['reference-at-tool-tail', toolHistory, omitted],
]) {
  console.log(JSON.stringify(await inspect(scenario, messages, reply)));
}
