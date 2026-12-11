// node tools/build_local_knowledge_model.mjs <directory with upstream weights and vocabulary>
import fs from 'node:fs';
import path from 'node:path';
import { createHash } from 'node:crypto';

const directory = process.argv[2];
function upstream(name, digest) {
  const data = fs.readFileSync(path.join(directory, name));
  if (createHash('sha256').update(data).digest('hex') !== digest) {
    throw Error('Unexpected upstream revision: ' + name);
  }
  return data;
}
const model = upstream('model.safetensors', '14b5eb39cb4ce5666da8ad1f3dc6be4346e9b2d601c073302fa0a31bf7943397');
const vocab = upstream('vocab.txt', '090a91cb4ec3969e9dd3bf9f0fb4bd88006a857737f4144c64acc03ed13db53b')
  .toString().trimEnd().split(/\r?\n/);
const headerEnd = 8 + Number(model.readBigUInt64LE());
const tensor = JSON.parse(model.subarray(8, headerEnd)).embeddings;
const [rows, dim] = tensor.shape;
if (vocab.length !== rows || tensor.dtype !== 'F32' || dim !== 256) throw Error('Unexpected tensor');
const selected = new Map();
let latin = 0;
for (const [i, token] of vocab.entries()) {
  const normalized = token.replace(/^▁/, '').toLowerCase();
  if (selected.has(normalized)) continue;
  if (!/^[\p{Script=Han}]{1,12}$/u.test(normalized)) {
    if (!/^[a-z]{2,24}$/.test(normalized) || !token.startsWith('▁') || latin >= 12000) continue;
    latin++;
  }
  selected.set(normalized, i);
}
const header = Buffer.alloc(10);
header.write('PQV1');
header.writeUInt16LE(dim, 4);
header.writeUInt32LE(selected.size, 6);
const records = [header];
for (const [token, row] of selected) {
  const name = Buffer.from(token);
  const start = headerEnd + tensor.data_offsets[0] + row * dim * 4;
  let peak = 0;
  for (let j = 0; j < dim; j++) peak = Math.max(peak, Math.abs(model.readFloatLE(start + 4 * j)));
  const scale = peak === 0 ? 1 : peak / 127;
  const record = Buffer.alloc(1 + name.length + 4 + dim);
  record[0] = name.length;
  name.copy(record, 1);
  record.writeFloatLE(scale, 1 + name.length);
  for (let j = 0; j < dim; j++) record.writeInt8(Math.round(model.readFloatLE(start + 4 * j) / scale), 5 + name.length + j);
  records.push(record);
}
const output = Buffer.concat(records);
fs.writeFileSync('assets/potion_zh_en_v1.bin', output);
console.log(selected.size + ' tokens, ' + output.length + ' bytes, SHA256 ' + createHash('sha256').update(output).digest('hex'));
