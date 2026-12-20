#!/usr/bin/env python3
"""Measures real Groq token usage for one Ora meeting (summary + speaker labels)
and prints cost per meeting. Uses the same prompts/params as the app."""
import os, json, urllib.request, urllib.error, random

KEY = os.environ["GROQ_API_KEY"]
MODEL = "openai/gpt-oss-120b"
PRICE_IN, PRICE_OUT = 0.33, 0.71   # $/1M tokens, console.groq.com/docs/models (Dec 2026)

def post(body):
    req = urllib.request.Request("https://api.groq.com/openai/v1/chat/completions",
        data=json.dumps(body).encode(), method="POST",
        headers={"Authorization": f"Bearer {KEY}", "Content-Type": "application/json", "User-Agent": "Ora-launch-check/1.0"})
    try:
        with urllib.request.urlopen(req, timeout=120) as r: return r.status, json.loads(r.read())
    except urllib.error.HTTPError as e: return e.code, e.read().decode()[:600]

# Old model status (shut down for free/dev tier on 2026-08-16 per Groq deprecations page)
s, j = post({"model": "llama-3.3-70b-versatile", "messages": [{"role": "user", "content": "ping"}], "max_tokens": 5})
print("llama-3.3-70b-versatile status:", s, (j if s != 200 else "OK"))

random.seed(7)
names = ["Don", "Sarah", "Mike"]
topics = ["the Q1 pricing change", "the Tulsa client onboarding", "hiring a part-time editor",
          "the TestFlight build", "renewal emails", "the budget for ads", "next week's demo"]
lines = []
words = 0
while words < 4500:   # ~30 minutes of talk at ~150 wpm
    n = random.choice(names); t = random.choice(topics)
    s_ = f"{n}: I think on {t} we should move by Friday, and I'll follow up with the team so we don't lose the thread on it, does that work for everyone?"
    lines.append(s_); words += len(s_.split())
transcript = " ".join(l.split(": ", 1)[1] for l in lines)

summary_prompt = open("scripts/summary_prompt.txt").read().replace("{TRANSCRIPT}", transcript)
calls = {
  "summary": {"model": MODEL, "reasoning_effort": "low", "include_reasoning": False,
              "max_completion_tokens": 4000, "temperature": 0.3,
              "messages": [{"role": "user", "content": summary_prompt}]},
  "speakers": {"model": MODEL, "reasoning_effort": "low", "include_reasoning": False,
               "max_completion_tokens": 16000, "temperature": 0.1,
               "messages": [{"role": "system", "content": "Split this raw meeting transcript into speaker turns formatted 'Name: text'. Only use names from the list. Do not change wording."},
                            {"role": "user", "content": f"Speakers present: Don, Sarah, Mike\n\nRaw transcript:\n{transcript}"}]},
}
tot_in = tot_out = 0
import time
for k, body in calls.items():
    for attempt in range(4):
        s, j = post(body)
        if s != 429: break
        print(k, "429 (free-tier TPM) — waiting 65s"); time.sleep(65)
    if s != 200: print(k, "FAILED", s, j); continue
    u = j["usage"]; tot_in += u["prompt_tokens"]; tot_out += u["completion_tokens"]
    content = j["choices"][0]["message"].get("content") or ""
    print(f"{k}: in={u['prompt_tokens']} out={u['completion_tokens']} content_chars={len(content)} starts={content[:80]!r}")
cost30 = tot_in / 1e6 * PRICE_IN + tot_out / 1e6 * PRICE_OUT
print(f"TOTAL ~30-min meeting ({words} words): in={tot_in} out={tot_out} cost=${cost30:.4f}; 60-min est=${cost30*2:.4f}")
