// Generates lib/protocol.g.dart and server/src/protocol.ts from messages.schema.json.
// `npm run gen` writes them; server/test/repo.test.ts checks they are up to date.
import { readFile, writeFile } from "node:fs/promises";
import { fileURLToPath } from "node:url";
import { FetchingJSONSchemaStore, InputData, JSONSchemaInput, quicktype } from "quicktype-core";

const root = new URL("../", import.meta.url);

async function render(lang, rendererOptions) {
  const schema = new JSONSchemaInput(new FetchingJSONSchemaStore());
  await schema.addSource({
    name: "Message",
    schema: await readFile(new URL("protocol/messages.schema.json", root), "utf8"),
  });
  const inputData = new InputData();
  inputData.addInput(schema);
  const { lines } = await quicktype({ inputData, lang, rendererOptions });
  return lines.join("\n");
}

export async function generate() {
  return {
    dart: await render("dart", {}),
    ts: await render("typescript", { "just-types": "true" }),
  };
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const { dart, ts } = await generate();
  await writeFile(new URL("lib/protocol.g.dart", root), dart);
  await writeFile(new URL("server/src/protocol.ts", root), ts);
}
