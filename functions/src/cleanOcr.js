/**
 * Cleans up garbled OCR text from a handwritten recipe using
 * Perplexity sonar (fast, no web search).
 *
 * Returns the cleaned text as a plain string — no JSON, no
 * structured output. The caller shows it in an editable field.
 */

const { retryWaitMs } = require("./perplexity");

const SONAR_URL = "https://api.perplexity.ai/chat/completions";

const SYSTEM_PROMPT =
  "You are a recipe OCR proofreader. The user gives you raw text " +
  "from an OCR scan of a HANDWRITTEN recipe card. Handwriting OCR " +
  "frequently confuses letters and numbers. Apply these fixes " +
  "aggressively:\n" +
  "- Number/letter swaps: 'l'/'I' for '1', 'O' for '0', 'z' for " +
  "'2', 'S' for '5', 'b' for '6'. Example: '121b' → '1/2 lb', " +
  "'1z' → '1/2', 'z0' → '2', 'ic' → '1 cup', '12 18' → '1/2 lb'.\n" +
  "- Measurement abbreviations: 'top.' → 'tsp.', 'T' or 'Tb' → " +
  "'Tbsp', 'c.' → 'cup', '0z' → 'oz'.\n" +
  "- Misspelled ingredients: fix to the correct English spelling " +
  "(e.g. 'parslel' → 'parsley', 'garuc' → 'garlic', 'flous' → " +
  "'flour', 'sugas' → 'sugar').\n" +
  "- Abbreviations: 'ar.' or 'gr.' before a meat → 'ground'.\n" +
  "- Each line is typically one ingredient with a quantity. If a " +
  "line starts with garbled characters that look like a number and " +
  "unit, fix them to a valid quantity.\n" +
  "Preserve the original structure and line breaks. Do not add, " +
  "remove, or reorder ingredients. Do not add instructions, " +
  "commentary, or formatting. Reply with ONLY the corrected " +
  "recipe text, nothing else.";

/**
 * @param {string} ocrText - raw OCR output
 * @param {string} apiKey - Perplexity API key
 * @param {{fetchImpl?: typeof fetch, sleep?: (ms: number) => Promise<void>}} [options]
 * @returns {Promise<string>} cleaned text
 */
async function cleanOcrText(ocrText, apiKey, {
  fetchImpl = fetch,
  sleep = (ms) => new Promise((r) => setTimeout(r, ms)),
} = {}) {
  if (typeof ocrText !== "string" || ocrText.length > 5000) {
    throw new Error("ocrText must be a string ≤ 5 000 chars");
  }
  const response = await fetchImpl(SONAR_URL, {
    method: "POST",
    headers: {
      Authorization: `Bearer ${apiKey}`,
      "Content-Type": "application/json",
    },
    body: JSON.stringify({
      model: "sonar",
      disable_search: true,
      temperature: 0,
      max_tokens: 2048,
      messages: [
        { role: "system", content: SYSTEM_PROMPT },
        { role: "user", content: ocrText },
      ],
    }),
  });

  if (response.status === 429) {
    const wait = retryWaitMs(response);
    if (wait !== null) {
      await sleep(wait);
      const retry = await fetchImpl(SONAR_URL, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${apiKey}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          model: "sonar",
          disable_search: true,
          temperature: 0,
          max_tokens: 2048,
          messages: [
            { role: "system", content: SYSTEM_PROMPT },
            { role: "user", content: ocrText },
          ],
        }),
      });
      if (!retry.ok) {
        throw new Error(`Perplexity API error (${retry.status})`);
      }
      const result = await retry.json();
      return extractContent(result);
    }
  }

  if (!response.ok) {
    throw new Error(`Perplexity API error (${response.status})`);
  }

  const result = await response.json();
  return extractContent(result);
}

function extractContent(result) {
  const content = result?.choices?.[0]?.message?.content;
  if (typeof content !== "string") {
    throw new Error("Invalid API response");
  }
  // Strip markdown code fences if the model wrapped it.
  return content
    .trim()
    .replace(/^```(?:\w+)?\s*/i, "")
    .replace(/\s*```$/i, "")
    .trim();
}

module.exports = { cleanOcrText };
