#!/usr/bin/env node
// Create a per-Crew-session copy of a ZCode personal provider config and add
// the provider/model selectors already present in Crew's CCR map.  Never log
// config contents: the source may contain provider credentials.
"use strict";

const fs = require("node:fs");
const path = require("node:path");

function fail(message) {
  console.error(`[crew-zcode-config] ${message}`);
  process.exit(1);
}

function argsOf(argv) {
  const out = {};
  for (let i = 2; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--list-models") out.listModels = true;
    else if (arg.startsWith("--")) {
      const key = arg.slice(2);
      if (i + 1 >= argv.length) fail(`missing value for ${arg}`);
      out[key] = argv[++i];
    } else fail(`unknown argument: ${arg}`);
  }
  return out;
}

function readJson(file, label) {
  try {
    return JSON.parse(fs.readFileSync(file, "utf8"));
  } catch (_) {
    fail(`cannot read valid ${label} JSON: ${file}`);
  }
}

function providerRules(config) {
  return config?.config?.providerConfigRules?.providerRules || [];
}

function selectedProviderId(config) {
  return config?.config?.defaultModelSelection?.providerId || "";
}

function modelIdsForSelectedProvider(config) {
  const selected = selectedProviderId(config);
  const rule = providerRules(config).find((item) => item.providerId === selected);
  const ids = rule?.config?.personalModelIds || [];
  return Array.isArray(ids) ? ids.filter((id) => typeof id === "string" && id) : [];
}

function crewModelSelectors(providerMapPath, keysPath) {
  const map = readJson(providerMapPath, "Crew provider-map");
  const providerList = map.Providers || map.providers || [];
  const knownKeys = new Set();
  try {
    for (const line of fs.readFileSync(keysPath, "utf8").split(/\r?\n/)) {
      const trimmed = line.trim();
      if (!trimmed || trimmed.startsWith("#")) continue;
      const eq = trimmed.indexOf("=");
      if (eq <= 0) continue;
      const value = trimmed.slice(eq + 1).trim();
      if (value) knownKeys.add(value);
    }
  } catch (_) {
    // A missing key file just means there is nothing to augment.
  }

  const selectors = [];
  const seen = new Set();
  for (const provider of providerList) {
    const apiKey = provider.api_key || provider.apiKey;
    if (!knownKeys.has(apiKey)) continue;
    const name = provider.name;
    if (typeof name !== "string" || !name) continue;
    for (const model of provider.models || []) {
      if (typeof model !== "string" || !model) continue;
      const selector = `${name}/${model}`;
      if (!seen.has(selector)) {
        seen.add(selector);
        selectors.push(selector);
      }
    }
  }
  return selectors;
}

function main() {
  const args = argsOf(process.argv);
  if (args.listModels) {
    if (!args.source) fail("--list-models requires --source");
    const config = readJson(args.source, "ZCode provider config");
    process.stdout.write(modelIdsForSelectedProvider(config).join("\n"));
    return;
  }

  if (!args.source || !args.dest || !args.providers || !args.keys) {
    fail("usage: crew-zcode-config.js --source FILE --dest FILE --providers FILE --keys FILE");
  }
  const config = readJson(args.source, "ZCode provider config");
  const targetId = selectedProviderId(config);
  const target = providerRules(config).find((item) => item.providerId === targetId);
  if (!target || !target.config || !Array.isArray(target.config.personalModelIds)) {
    fail("selected ZCode provider has no personalModelIds list; refusing to rewrite config");
  }

  const selectors = crewModelSelectors(args.providers, args.keys);
  const ids = target.config.personalModelIds;
  const order = Array.isArray(target.config.modelOrder) ? target.config.modelOrder : [];
  const idSet = new Set(ids);
  const orderSet = new Set(order);
  let added = 0;
  for (const selector of selectors) {
    if (!idSet.has(selector)) {
      ids.push(selector);
      idSet.add(selector);
      added++;
    }
    if (!orderSet.has(selector)) {
      order.push(selector);
      orderSet.add(selector);
    }
  }
  target.config.modelOrder = order;

  const dest = path.resolve(args.dest);
  fs.mkdirSync(path.dirname(dest), { recursive: true, mode: 0o700 });
  const tmp = `${dest}.tmp-${process.pid}`;
  try {
    fs.writeFileSync(tmp, `${JSON.stringify(config, null, 2)}\n`, { mode: 0o600 });
    fs.renameSync(tmp, dest);
    fs.chmodSync(dest, 0o600);
  } catch (error) {
    try { fs.unlinkSync(tmp); } catch (_) {}
    fail(`cannot write per-session ZCode provider config: ${error.message}`);
  }
  console.error(`[crew-zcode-config] prepared per-session provider config (${added} Crew model(s) added)`);
}

main();
