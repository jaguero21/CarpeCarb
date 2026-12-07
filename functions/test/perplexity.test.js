const test = require("node:test");
const assert = require("node:assert/strict");
const {
  sanitizeFoodInput, lookupFoods, isNotBilled, splitUnknownCarbs, listNames,
} = require("../src/perplexity");

const isInvalidArgument = (err) => err.code === "invalid-argument";

test("sanitizeFoodInput trims the ends and collapses spaces", () => {
  assert.equal(sanitizeFoodInput("  big   mac and fries \n"), "big mac and fries");
});

test("sanitizeFoodInput normalizes apostrophe and dash lookalikes", () => {
  assert.equal(sanitizeFoodInput("Wendy\u2019s chili \u2014 large"), "Wendy's chili - large");
});

test("sanitizeFoodInput rejects non-strings, too-short and too-long input", () => {
  assert.throws(() => sanitizeFoodInput(undefined), isInvalidArgument);
  assert.throws(() => sanitizeFoodInput(42), isInvalidArgument);
  assert.throws(() => sanitizeFoodInput(" a "), isInvalidArgument);
  assert.throws(() => sanitizeFoodInput("x".repeat(101)), isInvalidArgument);
});

const noSleep = async () => {};

/** A fetch stand-in that returns the given responses in order (repeating the last) and counts calls. */
function stubFetch(...responses) {
  const stub = async () => {
    stub.calls += 1;
    return responses[Math.min(stub.calls, responses.length) - 1];
  };
  stub.calls = 0;
  return stub;
}

function completion(content, finishReason = "stop") {
  const body = { choices: [{ message: { content }, finish_reason: finishReason }], citations: [] };
  return { status: 200, ok: true, json: async () => body, text: async () => JSON.stringify(body) };
}

function httpError(status) {
  return { status, ok: false, json: async () => ({}), text: async () => "error" };
}

/** A 429 response carrying a retry-after header, in the shape a real fetch Response would. */
function rateLimited(retryAfter) {
  return {
    status: 429, ok: false,
    headers: { get: (k) => (k.toLowerCase() === "retry-after" ? retryAfter : null) },
    json: async () => ({}),
    text: async () => "rate limited",
  };
}

test("lookupFoods does not retry output truncated at max_tokens", async () => {
  const fetchImpl = stubFetch(completion('[{"name":"Egg","carbs":1},{"name":"Ha', "length"));

  await assert.rejects(lookupFoods("an apple", "key", { fetchImpl, sleep: noSleep }), (err) => {
    assert.equal(err.code, "invalid-argument");
    assert.equal(isNotBilled(err), false);
    return true;
  });
  assert.equal(fetchImpl.calls, 1);
});

test("lookupFoods does not retry truncated output that fails to parse", async () => {
  // Greedy array match ends at the citation's "]", so this reaches the JSON-parse branch.
  const fetchImpl = stubFetch(completion('[{"name":"Egg","carbs":1,"details":"USDA [1]"},{"name":"Ha', "length"));

  await assert.rejects(lookupFoods("eggs and ham", "key", { fetchImpl, sleep: noSleep }), (err) => {
    assert.equal(err.code, "invalid-argument");
    assert.equal(isNotBilled(err), false);
    return true;
  });
  assert.equal(fetchImpl.calls, 1);
});

test("lookupFoods keeps a complete array that is followed by truncated prose", async () => {
  const fetchImpl = stubFetch(completion('[{"name":"Egg","carbs":1}] and then some trunc', "length"));

  const res = await lookupFoods("an egg", "key", { fetchImpl, sleep: noSleep });

  assert.equal(res.items.length, 1);
  assert.equal(res.items[0].name, "Egg");
  assert.equal(fetchImpl.calls, 1);
});

test("lookupFoods treats null array elements as no items, and they stay billed", async () => {
  const fetchImpl = stubFetch(completion("[null]"));

  await assert.rejects(lookupFoods("an apple", "key", { fetchImpl, sleep: noSleep }), (err) => {
    assert.equal(isNotBilled(err), false);
    return true;
  });
  assert.equal(fetchImpl.calls, 3);
});

test("lookupFoods treats null message content as billed", async () => {
  const fetchImpl = stubFetch(completion(null));

  await assert.rejects(lookupFoods("an apple", "key", { fetchImpl, sleep: noSleep }), (err) => {
    assert.equal(isNotBilled(err), false);
    return true;
  });
});

test("lookupFoods keeps a billed attempt billed when later attempts hit 5xx", async () => {
  const fetchImpl = stubFetch(completion("Sorry, I can't find that food."), httpError(503));

  await assert.rejects(lookupFoods("an apple", "key", { fetchImpl, sleep: noSleep }), (err) => {
    assert.equal(isNotBilled(err), false);
    return true;
  });
  assert.equal(fetchImpl.calls, 3);
});

test("lookupFoods gives up after three unparseable responses, all billed", async () => {
  const fetchImpl = stubFetch(completion("Sorry, I can't find that food."));

  await assert.rejects(lookupFoods("an apple", "key", { fetchImpl, sleep: noSleep }), (err) => {
    assert.equal(err.code, "internal");
    assert.equal(isNotBilled(err), false);
    return true;
  });
  assert.equal(fetchImpl.calls, 3);
});

// ── 429: one retry after the server's wait ──

test("lookupFoods retries once after a 429 with a short retry-after, then returns the items", async () => {
  const fetchImpl = stubFetch(
    rateLimited("1"),
    completion('[{"name":"Apple","carbs":25}]')
  );

  const res = await lookupFoods("an apple", "key", { fetchImpl, sleep: noSleep });

  assert.equal(res.items[0].name, "Apple");
  assert.equal(fetchImpl.calls, 2);
});

test("lookupFoods does not retry a 429 whose retry-after is over 2 seconds", async () => {
  const fetchImpl = stubFetch(rateLimited("5"));

  await assert.rejects(lookupFoods("an apple", "key", { fetchImpl, sleep: noSleep }), (err) => {
    assert.equal(err.code, "resource-exhausted");
    assert.equal(isNotBilled(err), true);
    return true;
  });
  assert.equal(fetchImpl.calls, 1);
});

test("lookupFoods gives up after a second 429 in a row", async () => {
  const fetchImpl = stubFetch(rateLimited("1"), rateLimited("1"));

  await assert.rejects(lookupFoods("an apple", "key", { fetchImpl, sleep: noSleep }), (err) => {
    assert.equal(err.code, "resource-exhausted");
    assert.equal(isNotBilled(err), true);
    return true;
  });
  assert.equal(fetchImpl.calls, 2);
});

test("lookupFoods marks repeated 5xx errors as not billed", async () => {
  const fetchImpl = stubFetch(httpError(503));

  await assert.rejects(lookupFoods("an apple", "key", { fetchImpl, sleep: noSleep }), (err) => {
    assert.equal(isNotBilled(err), true);
    return true;
  });
  assert.equal(fetchImpl.calls, 3);
});

test("lookupFoods marks an auth failure as not billed", async () => {
  const fetchImpl = stubFetch(httpError(401));

  await assert.rejects(lookupFoods("an apple", "key", { fetchImpl, sleep: noSleep }), (err) => {
    assert.equal(isNotBilled(err), true);
    return true;
  });
});

test("lookupFoods maps a valid completion", async () => {
  const fetchImpl = stubFetch(completion(
    '[{"name":"Apple","carbs":25,"protein":0.5,"fat":0.3,"fiber":4.4,"calories":95,"details":"USDA, 1 medium apple"}]'
  ));

  const res = await lookupFoods("an apple", "key", { fetchImpl, sleep: noSleep });

  assert.deepEqual(res, {
    items: [{
      name: "Apple", carbs: 25, protein: 0.5, fat: 0.3, fiber: 4.4, calories: 95, details: "USDA, 1 medium apple",
    }],
    citations: [],
  });
  assert.equal(fetchImpl.calls, 1);
});

// ── Unknown carb values (review #12) ──

/** Runs one lookup of a single completion and returns the mapped items. */
async function lookUp(content) {
  const fetchImpl = stubFetch(completion(content));
  const res = await lookupFoods("some food", "key", { fetchImpl, sleep: noSleep });
  return res.items;
}

test("lookupFoods keeps a missing carb value as null, never 0", async () => {
  const [item] = await lookUp('[{"name":"Mystery stew","carbs":null,"details":"No reliable source"}]');

  // A confident 0 g is worse than no answer for someone dosing insulin.
  assert.equal(item.carbs, null);
});

test("lookupFoods keeps a sourced zero as zero", async () => {
  const [item] = await lookUp('[{"name":"Water","carbs":0,"sourced":true}]');

  assert.equal(item.carbs, 0);
});

test("a zero the model did not source is unknown, not 0 g", async () => {
  // Seen from the real model: "pizza" came back as carbs 0 with details saying
  // no value could be sourced. Read as a real 0 g, that under-doses insulin.
  for (const content of [
    '[{"name":"Pizza","carbs":0,"sourced":false,"details":"Cannot source a value"}]',
    '[{"name":"Pizza","carbs":0,"details":"Cannot source a value"}]',
    '[{"name":"Pizza","carbs":"0 g","sourced":"true"}]',
  ]) {
    const [item] = await lookUp(content);
    assert.equal(item.carbs, null, content);
  }
});

test("a nonzero carb value is kept whatever the sourced flag says", async () => {
  // The model sometimes marks a correctly cited value unsourced. Only a zero
  // is dangerous enough to discard on the flag alone.
  const [item] = await lookUp('[{"name":"Pizza","carbs":36,"sourced":false}]');

  assert.equal(item.carbs, 36);
});

test("the sourced flag stays on the server", async () => {
  const [item] = await lookUp('[{"name":"Water","carbs":0,"sourced":true}]');

  assert.equal("sourced" in item, false);
});

test("lookupFoods treats negative and infinite numbers as no value", async () => {
  // 1e999 parses to Infinity.
  const [item] = await lookUp('[{"name":"Odd","carbs":-5,"protein":1e999,"fat":2}]');

  assert.equal(item.carbs, null);
  assert.equal(item.protein, null);
  assert.equal(item.fat, 2);
});

test("the prompt lets the model say a carb value is unknown", async () => {
  let body;
  const fetchImpl = async (_url, init) => {
    body = JSON.parse(init.body);
    return completion('[{"name":"Apple","carbs":25}]');
  };

  await lookupFoods("an apple", "key", { fetchImpl, sleep: noSleep });

  const system = body.messages.find((m) => m.role === "system").content;
  assert.match(system, /[Ss]et "carbs" to null/);
  assert.match(system, /Never invent a number you cannot source/);
  assert.doesNotMatch(system, /never refuse/i);
  // A generic food like "pizza" is answerable from a standard serving. Without
  // this the model reads "don't invent" as "refuse", and everyday lookups fail.
  assert.match(system, /A food named generically/);
  assert.match(system, /standard reference serving/);
  // The server discards a 0 that is not marked sourced, so the prompt must
  // ask for the flag, and must say 0 never means "not found".
  assert.match(system, /"sourced" \(boolean/);
  assert.match(system, /Never use 0 to mean you could not find a value/);
  // Chains publish different values per country; without a default the model
  // mixed French, Belgian and US McDonald's figures.
  assert.match(system, /Assume the United States/);
});

test("splitUnknownCarbs separates foods with no carb value from the rest", () => {
  const { known, unknownNames } = splitUnknownCarbs([
    { name: "Burger", carbs: 30 },
    { name: "Fries", carbs: null },
    { name: "Water", carbs: 0 },
  ]);

  assert.deepEqual(known.map((i) => i.name), ["Burger", "Water"]);
  assert.deepEqual(unknownNames, ["Fries"]);
});

test("listNames joins names the way a sentence would", () => {
  assert.equal(listNames(["fries"]), "fries");
  assert.equal(listNames(["fries", "shake"]), "fries and shake");
  assert.equal(listNames(["fries", "shake", "cake"]), "fries, shake and cake");
});

// ── Logging (health data must not reach Cloud Logging) ──

/** Captures every console line written while [run] executes. */
async function captureLogs(run) {
  const lines = [];
  const originals = { log: console.log, error: console.error, warn: console.warn };
  for (const level of Object.keys(originals)) {
    console[level] = (...args) => lines.push(args.map(String).join(" "));
  }
  try {
    await run();
  } finally {
    Object.assign(console, originals);
  }
  return lines;
}

test("lookupFoods never logs the food text or the model's output", async () => {
  const lines = await captureLogs(async () => {
    // A successful lookup.
    await lookupFoods("secret mystery stew", "key", {
      fetchImpl: stubFetch(completion(
        '[{"name":"Zanzibar pudding","carbs":null,"details":"PRIVATE-DETAIL"}]'
      )),
      sleep: noSleep,
    });
    // Output that never parses, on every attempt.
    await lookupFoods("secret mystery stew", "key", {
      fetchImpl: stubFetch(completion("PRIVATE-GARBAGE with no array")),
      sleep: noSleep,
    }).catch(() => {});
    // An array that looks parseable and isn't: this reaches JSON.parse, whose
    // error message quotes the text it choked on.
    await lookupFoods("secret mystery stew", "key", {
      fetchImpl: stubFetch(completion('[PRIVATE-GARBAGE not json]')),
      sleep: noSleep,
    }).catch(() => {});
    // A malformed API response.
    const malformed = {
      status: 200, ok: true,
      json: async () => ({ choices: [], note: "PRIVATE-STRUCT" }),
      text: async () => "",
    };
    await lookupFoods("secret mystery stew", "key", {
      fetchImpl: stubFetch(malformed), sleep: noSleep,
    }).catch(() => {});
  });

  assert.ok(lines.length > 0, "expected some logging to inspect");
  for (const line of lines) {
    assert.doesNotMatch(line, /mystery stew|Zanzibar|PRIVATE/, `leaked: ${line}`);
  }
});

test("a carb value written as a negative string is unknown, not positive", async () => {
  // Without the sign the regex returns 5 — a number nobody reported.
  const [item] = await lookUp('[{"name":"Odd","carbs":"-5"}]');

  assert.equal(item.carbs, null);
});

test("a plain number as a string is read, with or without a unit", async () => {
  const [plain] = await lookUp('[{"name":"Roll","carbs":"12"}]');
  const [grams] = await lookUp('[{"name":"Bun","carbs":"12 g"}]');

  assert.equal(plain.carbs, 12);
  assert.equal(grams.carbs, 12);
});

test("a number mined out of prose is unknown, not a carb count", async () => {
  // "1 serving = 45 g" used to come back as 1 — a number nobody stated, which
  // the app would have logged and counted like any other.
  const items = await lookUp(
    '[{"name":"Bagel","carbs":"1 serving = 45 g"},' +
    '{"name":"Rice","carbs":"2/3 cup: 30g"},' +
    '{"name":"Stew","carbs":"about 12"},' +
    '{"name":"Roll","carbs":"12-15 g"}]'
  );

  assert.deepEqual(items.map((i) => i.carbs), [null, null, null, null]);
});

test("a failed Perplexity call does not log its error body", async () => {
  const leaky = {
    status: 400,
    ok: false,
    json: async () => ({}),
    text: async () => 'invalid request: {"content":"secret mystery stew"}',
  };

  const lines = await captureLogs(async () => {
    await lookupFoods("secret mystery stew", "key", {
      fetchImpl: stubFetch(leaky),
      sleep: noSleep,
    }).catch(() => {});
  });

  assert.ok(lines.length > 0, "expected some logging to inspect");
  for (const line of lines) {
    assert.doesNotMatch(line, /mystery stew|secret/, `leaked: ${line}`);
  }
});

// ── Weight-aware prompt injection ──

test("lookupFoods includes weight instruction in system prompt when weight is provided", async () => {
  let body;
  const fetchImpl = async (_url, init) => {
    body = JSON.parse(init.body);
    return completion('[{"name":"Chicken breast","carbs":0}]');
  };

  await lookupFoods("150g chicken breast", "key", { fetchImpl, sleep: noSleep, weight: "150 g" });

  const system = body.messages.find((m) => m.role === "system").content;
  assert.match(system, /150 g/);
  assert.match(system, /Return nutrition values for exactly that weight/);
  assert.match(system, /Note the weight in the details field/);
});

test("lookupFoods does not include weight instruction when weight is absent", async () => {
  let body;
  const fetchImpl = async (_url, init) => {
    body = JSON.parse(init.body);
    return completion('[{"name":"Apple","carbs":25}]');
  };

  await lookupFoods("an apple", "key", { fetchImpl, sleep: noSleep });

  const system = body.messages.find((m) => m.role === "system").content;
  assert.doesNotMatch(system, /Return nutrition values for exactly that weight/);
});
