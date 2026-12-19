"""Gives the same test videos to our rules and to AI models, and counts the wrong cuts.

Run it through scripts/line-test.sh. Nothing is sent without --send, and real people's words also need --real.
"""
import argparse, hashlib, json, math, os, statistics, sys, threading, time
from collections import defaultdict
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

HERE = Path(__file__).parent
HOME = HERE.parent.parent / "LineTest"  # Git ignores it: keys, real words and answers.

# Dollars for a million tokens in and out, from each company's own price page on 19 December 2026.
MODELS = {
    "claude-haiku-5-5": ("anthropic", 0.10, 0.50), "claude-sonnet-5-5": ("anthropic", 2, 10), "claude-opus-5-5": ("anthropic", 4, 20),
    "gpt-6-luna": ("openai", 0.10, 0.50), "gpt-6.2-sol": ("openai", 2, 10), "gpt-6.3-astra": ("openai", 8, 40),
}
# Through OpenRouter: the most we'd pay, the dated name it may answer with, and what it's asked for when it has no medium effort.
# From OpenRouter's public list on 19 December 2026. The real cost comes back with every answer.
ROUTED = {
    "deepseek/deepseek-v4.1-flash-1214": (0.15, 0.60, "deepseek/deepseek-v4.1-flash-20261214", "high"),
    "deepseek/deepseek-v4-pro-0813": (1.32, 3.96, "deepseek/deepseek-v4-pro-20260813", "high"),
    "qwen/qwen4-35b-a3b": (0.06, 0.36, "qwen/qwen4-35b-a3b-20261203", "high"),
    "qwen/qwen4-max": (1.425, 4.275, "qwen/qwen4-max-20261115", "high"),
    "z-ai/glm-5.3-flash": (0.15, 0.50, "z-ai/glm-5.3-flash-20260826", "high"),
    "z-ai/glm-5.4": (1.40, 4.40, "z-ai/glm-5.4-20261202", "high"),
    "moonshotai/kimi-k3.1-pro": (2, 10, "moonshotai/kimi-k3.1-pro-20261023", "high"),
    "minimax/minimax-m4": (0.80, 3.10, "minimax/minimax-m4-20261203", "medium"),
    "tencent/hy4": (0.417, 1.25, "tencent/hy4-20261104", "high"),
    "xiaomi/mimo-v2.6-pro": (0.435, 0.87, "xiaomi/mimo-v2.6-pro-20260921", "medium"),
    "stepfun/step-5": (1, 2.70, "stepfun/step-5-20261130", "medium"),
    "openai/gpt-6-luna": (0.10, 0.50, "openai/gpt-6-luna-20260922", "medium"),
    "openai/gpt-6.2-sol": (2, 10, "openai/gpt-6.2-sol-20261117", "medium"),
    "openai/gpt-6.3-astra": (8, 40, "openai/gpt-6.3-astra-20261211", "medium"),
}
DIRECT = list(MODELS)
MODELS |= {model: ("openrouter", into, out) for model, (into, out, _, _) in ROUTED.items()}
KEYS = {"anthropic": "ANTHROPIC_API_KEY", "openai": "OPENAI_API_KEY", "openrouter": "OPENROUTER_API_KEY"}
MAX_TOKENS = 8000
NUMBERS = {"type": "array", "items": {"type": "integer"}}
SCHEMA = {"type": "object", "properties": {"cut": NUMBERS, "check": NUMBERS}, "required": ["cut", "check"], "additionalProperties": False}


# What is sent, and what comes back

def prompt(case):
    lines = [f'{n}. (quiet {p["quietBefore"]:.1f}) {p["text"]}' for n, p in enumerate(case["pieces"], 1)]
    return "<lines>\n" + "\n".join(lines) + "\n</lines>"


class Unusable(Exception):
    """The model answered, but the app couldn't use it."""


def level(model, effort):
    return ROUTED[model][3] if model in ROUTED and effort == "medium" else effort


def ask_routed(client, model, effort, rules, case):
    into, out, dated, _ = ROUTED[model]
    started = time.monotonic()
    reply = client.chat.completions.create(
        model=model, max_tokens=MAX_TOKENS, messages=[{"role": "system", "content": rules}, {"role": "user", "content": prompt(case)}],
        response_format={"type": "json_schema", "json_schema": {"name": "cut", "strict": True, "schema": SCHEMA}},
        extra_body={"reasoning": {"effort": effort}, "provider": {"require_parameters": True, "max_price": {"prompt": into, "completion": out}}})
    if not reply.choices or reply.choices[0].finish_reason not in ("stop", "length", "content_filter"):
        raise RuntimeError(f"no answer came back: {(reply.model_extra or {}).get('error') or reply.choices}")
    if reply.model not in (model, dated):
        raise RuntimeError(f"asked for {model}, got {reply.model}")
    choice, extra = reply.choices[0], reply.usage.model_extra or {}
    stopped = "refusal" if choice.message.refusal else None if choice.finish_reason == "stop" else choice.finish_reason
    return {"text": choice.message.content or "", "stopped": stopped, "tokens": (reply.usage.prompt_tokens, reply.usage.completion_tokens),
            "seconds": time.monotonic() - started, "cost": extra.get("cost"), "host": (reply.model_extra or {}).get("provider")}


def ask(client, model, effort, rules, case):
    """The answer's text, the tokens it used and how long it took. No stand-in model: every answer has to be this model's own."""
    if model in ROUTED:
        for _ in range(30):  # It sets money aside for answers on their way, and says no until that's settled. Waiting isn't counted as the model's time.
            try:
                return ask_routed(client, model, effort, rules, case)
            except Exception as error:
                if getattr(error, "status_code", None) != 402 or "in-flight" not in str(error):
                    raise
                time.sleep(4)
    started = time.monotonic()
    if MODELS[model][0] == "anthropic":
        reply = client.messages.create(
            model=model, max_tokens=MAX_TOKENS, system=rules, messages=[{"role": "user", "content": prompt(case)}],
            output_config={"effort": effort, "format": {"type": "json_schema", "schema": SCHEMA}})
        tokens = (reply.usage.input_tokens, reply.usage.output_tokens)
        stopped = None if reply.stop_reason == "end_turn" else str(reply.stop_reason)
        text = "".join(block.text for block in reply.content if block.type == "text")
    else:
        reply = client.responses.create(
            model=model, max_output_tokens=MAX_TOKENS, instructions=rules, input=prompt(case), store=False,
            reasoning={"effort": effort}, text={"format": {"type": "json_schema", "name": "cut", "strict": True, "schema": SCHEMA}})
        tokens = (reply.usage.input_tokens, reply.usage.output_tokens)
        refused = any(part.type == "refusal" for item in reply.output if item.type == "message" for part in item.content)
        stopped = "refusal" if refused else None if reply.status == "completed" else str(reply.status)
        text = reply.output_text
    if not reply.model.startswith(model):
        raise RuntimeError(f"asked for {model}, got {reply.model}")
    return {"text": text, "stopped": stopped, "tokens": tokens, "seconds": time.monotonic() - started}


def left_in(answer, case):
    """The numbers of the lines that stay, from 0. The app would fall back to our rules whenever this fails."""
    if answer["stopped"]:
        raise Unusable(answer["stopped"])
    try:
        cut = json.loads(answer["text"])["cut"]
    except (ValueError, KeyError, TypeError) as error:
        raise Unusable("not in the right shape") from error
    count = len(case["pieces"])
    if not all(type(n) is int and 1 <= n <= count for n in cut):
        raise Unusable("a line that doesn't exist")
    if len(set(cut)) == count:
        raise Unusable("cut everything")
    return [n for n in range(count) if n + 1 not in cut]


# Scoring

def common(a, b):
    row = [0] * (len(b) + 1)
    for x in a:
        before = 0
        for n, y in enumerate(b, 1):
            before, row[n] = row[n], before + 1 if x == y else max(row[n], row[n - 1])
    return row[-1]


def score(heard, case):
    """How many words were lost and how many shouldn't be there, against the closest right answer."""
    def against(wanted):
        same = common(heard, wanted)
        return len(wanted) - same, len(heard) - same
    return min((against(wanted) for wanted in case["wanted"]), key=sum)


def signs(case, kept):
    return [sign for n in kept for sign in case["pieces"][n]["signs"]]


def best_possible(case):
    """The right lines, or None when no choice of lines gives the right answer."""
    for wanted in case["wanted"]:
        ways = {0: []}
        for n, piece in enumerate(case["pieces"]):
            size = len(piece["signs"])
            for done, kept in list(ways.items()):
                if size and wanted[done:done + size] == piece["signs"]:
                    ways.setdefault(done + size, kept + [n])
        if len(wanted) in ways:
            return ways[len(wanted)]
    return None


def kind(case):
    return "real" if case["group"] == "real" else "made up" if case["group"].startswith("made up") else "written"


def row(name, results, note=""):
    """`results` is a list of (case, lost, extra), or (case, None, None) for an answer the app couldn't use."""
    total = len(results)
    if not total:
        return f"{name:<34} nothing to score"
    perfect = sum(lost == 0 and extra == 0 for _, lost, extra in results)
    share, cells = perfect / total, []
    for group in ("made up", "written", "real"):
        part = [r for r in results if kind(r[0]) == group]
        cells.append(f"{sum(l == 0 and e == 0 for _, l, e in part)}/{len(part)}" if part else "-")
    unusable = sum(lost is None for _, lost, _ in results)
    give = 1.96 * math.sqrt(max(share * (1 - share), 0.25 / total) / total)
    return (f"{name:<34} {share:>4.0%} ±{give:<4.0%} {cells[0]:>8} {cells[1]:>8} {cells[2]:>6} {sum(bool(l) for _, l, _ in results):>6}"
            f" {sum(bool(e) for _, _, e in results):>6} {unusable:>8}  {note}")


HEAD = f"{'':<34} {'right':>10} {'made up':>8} {'written':>8} {'real':>6} {'lost':>6} {'extra':>6} {'unusable':>8}"


# Running

def keys():
    found, file = {}, HOME / ".env"
    if file.exists():
        for line in file.read_text().splitlines():
            name, _, value = line.partition("=")
            if name.strip() in KEYS.values() and value.strip():
                found[name.strip()] = value.strip()
    return found


def clients(found):
    # Other tools on this Mac point these at their own servers and accounts. This test only uses its own keys, at the real addresses.
    for name in list(os.environ):
        if name.startswith(("ANTHROPIC_", "OPENAI_", "OPENROUTER_")):
            del os.environ[name]
    ready = {}
    if KEYS["anthropic"] in found:
        import anthropic
        ready["anthropic"] = anthropic.Anthropic(api_key=found[KEYS["anthropic"]], base_url="https://api.anthropic.com", timeout=120)
    if KEYS["openai"] in found:
        import openai
        ready["openai"] = openai.OpenAI(api_key=found[KEYS["openai"]], base_url="https://api.openai.com/v1", timeout=120)
    if KEYS["openrouter"] in found:
        import openai
        ready["openrouter"] = openai.OpenAI(api_key=found[KEYS["openrouter"]], base_url="https://openrouter.ai/api/v1", timeout=120)
    return ready


def cost(model, tokens):
    return (tokens[0] * MODELS[model][1] + tokens[1] * MODELS[model][2]) / 1e6


def paid(answer):
    """What the answer really cost when we were told, or the price list otherwise."""
    return answer["cost"] if answer.get("cost") is not None else cost(answer["model"], answer["tokens"])


def guess(model, rules, case):
    """Before anything is sent. Roughly 3.5 letters a token, and 800 tokens of thinking and answer."""
    return cost(model, ((len(rules) + len(prompt(case))) / 3.5, 800))


def pick(cases, size):
    """Every written and real video, and as many made-up ones of each kind as asked for."""
    groups = defaultdict(list)
    for case in cases:
        groups[case["group"]].append(case)
    return [case for group in groups.values() for case in (group[:size] if kind(group[0]) == "made up" else group)]


def main():
    options = argparse.ArgumentParser(description=__doc__)
    options.add_argument("--send", action="store_true", help="really ask the models, which costs money")
    options.add_argument("--real", action="store_true", help="also use the real videos in LineTest/real")
    options.add_argument("--models", nargs="+", choices=MODELS, default=DIRECT)
    options.add_argument("--effort", choices=["none", "low", "medium", "high"], default="medium")
    options.add_argument("--made-up", type=int, default=8, help="how many of each kind of made-up video")
    options.add_argument("--times", type=int, default=1, help="how often each model gets each video")
    options.add_argument("--limit", type=float, default=8, help="stop before spending more dollars than this")
    options.add_argument("--at-once", type=int, default=8, help="how many questions wait for an answer at the same time")
    options.add_argument("--wrong", action="store_true", help="show every wrong cut")
    options = options.parse_args()

    rules = (HERE / "rules.md").read_text()
    cases = [c for c in json.loads((HOME / "cases.json").read_text()) if options.real or kind(c) != "real"]
    cases = pick(cases, options.made_up)
    jobs = [(m, c, n) for n in range(options.times) for c in cases for m in options.models]

    print(f"{len(cases)} videos\n\n{HEAD}")
    everything = [(c, *score(signs(c, range(len(c["pieces"]))), c)) for c in cases]
    best = [(c, *(score(signs(c, kept), c) if (kept := best_possible(c)) else (1, 1))) for c in cases]
    print(row("keep every line", everything))
    print(row("our rules today", [(c, *score(c["rules"], c)) for c in cases]))
    print(row("the best anyone could do", best))

    if not options.send:
        print("\nNothing was sent. A rough guess at the cost, before any answers are known:")
        for model in options.models:
            print(f"  {model:<34} ${sum(guess(m, rules, c) for m, c, _ in jobs if m == model):.2f}")
        print(f"  {'all':<34} ${sum(guess(m, rules, c) for m, c, _ in jobs):.2f}   It stops at ${options.limit:.2f}.")
        return

    ready = clients(keys())
    missing = {MODELS[m][0] for m in options.models} - ready.keys()
    if missing:
        sys.exit("\nNo key for " + " or ".join(sorted(missing)) + ". Nothing was sent. Run: scripts/line-test.sh key")

    # Answers are kept, so the same question is never paid for twice.
    store, lock = HOME / "answers.jsonl", threading.Lock()
    known = {}
    if store.exists():
        for line in store.read_text().splitlines():
            saved = json.loads(line)
            known[saved["id"]] = saved
    spent, held, stopped, failed = 0.0, 0.0, set(), defaultdict(list)

    def name(job):
        model, case, time_asked = job
        return hashlib.sha256(json.dumps([model, level(model, options.effort), time_asked, rules, prompt(case), SCHEMA]).encode()).hexdigest()

    def run(job):
        nonlocal spent, held
        model, case, _ = job
        if name(job) in known or model in stopped:
            return
        most = cost(model, (len(rules) + len(prompt(case)), MAX_TOKENS))
        with lock:
            if spent + held + most > options.limit:
                failed[model].append("stopped at the spending limit")
                return
            held += most
        try:
            answer = ask(ready[MODELS[model][0]], model, level(model, options.effort), rules, case)
            answer |= {"id": name(job), "model": model, "case": case["id"]}
            with lock:
                spent += paid(answer)
                known[answer["id"]] = answer
                with store.open("a") as file:
                    file.write(json.dumps(answer) + "\n")
        except Exception as error:  # A connection, a key or a limit says nothing about the model, so it's never scored as a wrong cut.
            with lock:
                failed[model].append(f"{type(error).__name__}: {str(error)[:160]}")
        finally:
            with lock:
                held -= most

    # One question each first, so a wrong key or name stops that model before the rest are sent.
    for model in options.models:
        run(next(job for job in jobs if job[0] == model))
        if failed[model]:
            stopped.add(model)
    with ThreadPoolExecutor(options.at_once) as pool:
        list(pool.map(run, jobs))

    print()
    for model in options.models:
        results, answers = [], []
        for job in jobs:
            answer = known.get(name(job))
            if job[0] != model or not answer:
                continue
            answers.append(answer)
            try:
                kept = left_in(answer, job[1])
                results.append((job[1], *score(signs(job[1], kept), job[1])))
                why = None if results[-1][1:] == (0, 0) else " / ".join(job[1]["pieces"][n]["text"] for n in kept)
            except Unusable as error:
                results.append((job[1], None, None))
                why = f"unusable: {error}"
            if options.wrong and why:
                print(f"  {model} {job[1]['id']}\n    said {' / '.join(p['text'] for p in job[1]['pieces'])}\n    kept {why}")
        note = ""
        if answers:
            each = statistics.mean(paid(a) for a in answers)
            note = f"{each * 100:.2f}¢ a video, {statistics.median(a['seconds'] for a in answers):.1f} s"
        print(row(model, results, note))
        if failed[model]:
            print(f"    {len(failed[model])} not asked or not answered, and not counted: {failed[model][0]}")
    print(f"\nThis run cost about ${spent:.2f}.")


if __name__ == "__main__":
    main()
