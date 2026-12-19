"""Asks an AI model to turn everyday requests into edits, and compares its answers with the ones in cases.py.

    LineTest/python/bin/python scripts/pip-test/run.py            one round. Costs about 11 cents, stops at $0.15
    LineTest/python/bin/python scripts/pip-test/run.py --again    adds another round
    LineTest/python/bin/python scripts/pip-test/run.py --show     prints the saved rounds. Sends nothing

It asks one at a time, because OpenRouter holds back the most each request could cost. Only made-up videos are sent. Answers are kept in LineTest, which Git ignores."""
import concurrent.futures, importlib.util, json, pathlib, sys, threading, time
from cases import CASES, VIDEOS

here = pathlib.Path(__file__).resolve().parent
home = here.parent.parent / "LineTest"
saved = home / "pip-answers.jsonl"
spec = importlib.util.spec_from_file_location("line_test", here.parent / "line-test" / "run.py")
line_test = importlib.util.module_from_spec(spec)
spec.loader.exec_module(line_test)

MODEL, LIMIT = "openai/gpt-6.2-sol", 0.15
numbers = {"type": "array", "items": {"type": "integer"}}
SHAPE = {"type": "object", "additionalProperties": False, "required": ["kind", "cut", "pace", "start", "zoom", "captions", "say"], "properties": {
    "kind": {"type": "string", "enum": ["edit", "ask", "none"]}, "cut": numbers, "pace": {"type": "string", "enum": ["same", "relaxed", "natural", "tight"]},
    "start": {"type": "integer"}, "zoom": numbers, "captions": {"type": "string", "enum": ["same", "on", "off"]}, "say": {"type": "string"}}}


def question(case):
    lines = "\n".join(f"{i}. ({length:.1f} s) {text}" for i, (text, length) in enumerate(VIDEOS[case["video"]], 1))
    return f"<lines>\n{lines}\n</lines>\n\n<request>{case['request']}</request>"


def problems(case, answer):
    """Everything wrong with an answer. Empty means it's right."""
    cut, lengths = set(answer["cut"]), [length for _, length in VIDEOS[case["video"]]]
    changes = bool(cut or answer["zoom"] or answer["start"] or answer["pace"] != "same" or answer["captions"] != "same")
    if answer["kind"] not in case["kinds"]: return [f"answered '{answer['kind']}'"]
    if answer["kind"] != "edit": return ["said no edit, but made one"] if changes else []
    found = []
    if not cut <= set(range(1, len(lengths) + 1)): return ["cut a line that doesn't exist"]
    if missed := case["must"] - cut: found.append(f"left in {sorted(missed)}")
    if lost := cut - case["must"] - case["may"]: found.append(f"cut {sorted(lost)}")
    for name in ("pace", "start", "captions"):
        if answer[name] not in case[name]: found.append(f"{name} {answer[name]}")
    if set(answer["zoom"]) != case["zoom"]: found.append(f"zoom {answer['zoom']}")
    if case["also"] and not case["also"](cut): found.append(f"wrong lines for this one: {sorted(cut)}")
    left = sum(length for i, length in enumerate(lengths, 1) if i not in cut)
    if case["longest"] and left > case["longest"]: found.append(f"{left:.1f} s long")
    if not cut - {0} and not changes and "none" not in case["kinds"]: found.append("changed nothing")
    return found


def main():
    rounds = [json.loads(line) for line in saved.read_text().splitlines()] if saved.exists() else []
    if "--show" not in sys.argv:
        # A round that was cut short is finished before another one starts.
        number = max([r["round"] for r in rounds], default=1)
        missing = [i for i in range(len(CASES)) if not any(r["round"] == number and r["case"] == i for r in rounds)]
        if not missing:
            if "--again" not in sys.argv: sys.exit("There is a round already. Add --again for another, or --show to see it.")
            number, missing = number + 1, list(range(len(CASES)))
        client = line_test.clients(line_test.keys())["openrouter"]
        rules, spent, lock = (here / "rules.md").read_text(), [0.0], threading.Lock()

        def ask(index):
            if spent[0] > LIMIT: return None
            started = time.monotonic()
            reply = client.chat.completions.create(
                model=MODEL, max_tokens=3000, messages=[{"role": "system", "content": rules}, {"role": "user", "content": question(CASES[index])}],
                response_format={"type": "json_schema", "json_schema": {"name": "edits", "strict": True, "schema": SHAPE}},
                extra_body={"reasoning": {"effort": "medium"}, "provider": {"require_parameters": True, "max_price": {"prompt": 2, "completion": 10}}})
            cost = (reply.usage.model_extra or {}).get("cost") or 0
            row = {"round": number, "case": index, "request": CASES[index]["request"], "seconds": time.monotonic() - started, "cost": cost,
                   "answer": json.loads(reply.choices[0].message.content)}
            with lock:
                spent[0] += cost
                with saved.open("a") as file: file.write(json.dumps(row) + "\n")
            return row

        with concurrent.futures.ThreadPoolExecutor(1) as pool:
            jobs = [pool.submit(ask, index) for index in missing]
            for job in jobs:
                try: rounds += [row] if (row := job.result()) else []
                except Exception as error: print("No answer:", type(error).__name__, str(error)[:200])

    totals = {}
    for row in sorted(rounds, key=lambda r: (r["case"], r["round"])):
        case, answer = CASES[row["case"]], row["answer"]
        wrong = problems(case, answer)
        right, all_of = totals.get(case["group"], (0, 0))
        totals[case["group"]] = (right + (not wrong), all_of + 1)
        edits = {k: v for k, v in answer.items() if k not in ("say",) and v not in ([], 0, "same")}
        print(f"{'ok   ' if not wrong else 'WRONG'} {case['video']:9} “{case['request']}” {edits} “{answer['say']}”" + (f"  <- {'; '.join(wrong)}" if wrong else ""))
    print()
    for group, (right, all_of) in totals.items(): print(f"{group}: {right} of {all_of}")
    waits = sorted(r["seconds"] for r in rounds)
    if waits: print(f"All: {sum(r for r, _ in totals.values())} of {len(rounds)}. Usual wait {waits[len(waits) // 2]:.1f} s, longest {waits[-1]:.1f} s. Cost ${sum(r['cost'] for r in rounds):.3f}")


if __name__ == "__main__": main()
