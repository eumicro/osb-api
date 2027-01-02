-- Replace the OpenFGA init script. The OSB renderer blanks ${...} values.
UPDATE templates
SET content = regexp_replace(
    content,
    '  init\.mjs: \|\n(?:    .*\n|\n)*',
    $script$  init.mjs: |
    #!/usr/bin/env node
    // Idempotent: ensure OpenFGA store + authorization model exist.
    // No dollar-brace placeholders: the OSB renderer would blank them.
    import { readFileSync } from "node:fs";

    const OPENFGA_URL = process.env.OPENFGA_URL ?? "http://openfga:8080";
    const STORE_NAME = process.env.OPENFGA_STORE_NAME ?? "domain-service";
    const MODEL_FILE = process.env.OPENFGA_MODEL_FILE ?? "/model/model.json";

    async function waitForOpenFga() {
      console.log("Waiting for OpenFGA at " + OPENFGA_URL);
      for (let i = 0; i < 60; i++) {
        try {
          const response = await fetch(OPENFGA_URL + "/healthz");
          if (response.ok) return;
        } catch {
          // retry
        }
        await new Promise((resolve) => setTimeout(resolve, 2000));
      }
      throw new Error("OpenFGA not healthy at " + OPENFGA_URL);
    }

    async function resolveStoreId() {
      const listed = await fetch(OPENFGA_URL + "/stores");
      if (!listed.ok) {
        throw new Error("List stores failed: " + listed.status + " " + (await listed.text()));
      }
      const body = await listed.json();
      const existing = (body.stores ?? []).find((store) => store.name === STORE_NAME);
      if (existing?.id) return existing.id;

      console.log("Creating store " + STORE_NAME);
      const created = await fetch(OPENFGA_URL + "/stores", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ name: STORE_NAME }),
      });
      if (!created.ok) {
        throw new Error("Create store failed: " + created.status + " " + (await created.text()));
      }
      const store = await created.json();
      if (!store.id) throw new Error("Create store response missing id");
      return store.id;
    }

    async function writeModel(storeId) {
      const model = JSON.parse(readFileSync(MODEL_FILE, "utf8"));
      console.log("Writing authorization model to store " + storeId);
      const response = await fetch(OPENFGA_URL + "/stores/" + storeId + "/authorization-models", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify(model),
      });
      if (!response.ok) {
        throw new Error("Write model failed: " + response.status + " " + (await response.text()));
      }
    }

    await waitForOpenFga();
    const storeId = await resolveStoreId();
    console.log("Store id: " + storeId);
    await writeModel(storeId);
    console.log("OpenFGA init complete (store=" + STORE_NAME + ").");
$script$,
    'n')
WHERE id = 'tpl-domain-stack';
