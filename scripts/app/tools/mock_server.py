"""Local preview only: serves web/ and fakes api.ashx in memory (no IIS, no SQL)."""
import json, uuid, random, datetime, sys, pathlib, http.server, urllib.parse
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import importlib.util
spec = importlib.util.spec_from_file_location("seed", pathlib.Path(__file__).parent / "make_seed.py")
seed = importlib.util.module_from_spec(spec); spec.loader.exec_module(seed)

WEB = pathlib.Path(__file__).resolve().parent.parent / "web"
now = lambda: datetime.datetime.now(datetime.timezone.utc)
iso = lambda d: d.strftime("%Y-%m-%dT%H:%M:%SZ") if d else None
EXAMS = {c: dict(ExamCode=c, Title=t, Vendor=v, DurationMin=m, QuestionCount=n, PassPercent=p) for c, t, v, m, n, p in seed.EXAMS}
QS = {}
rnd = random.Random(1)
for i, (e, d, k, stem, opts, cor, ex) in enumerate(seed.Q, 1):
    order = list(range(len(opts))); rnd.shuffle(order)
    QS[i] = dict(id=i, exam=e, domain=d, kind=k, stem=stem, options=[opts[j] for j in order], correct=sorted(order.index(j) for j in cor), ex=ex)
ATT, ANS = {}, {}
SET = dict(mode="TRAINING", open=[], pub=False)
USER, ADMIN = "sara.m@eubs.ch", True

def mistakes(exam):
    last = {}
    for (aid, q), a in sorted(ANS.items(), key=lambda kv: kv[1]["at"]):
        t = ATT[aid]
        if t["exam"] == exam and t["user"] == USER and (t["sub"] or t["mode"] != "E"): last[q] = a["ok"]
    return [q for q, ok in last.items() if not ok]

class H(http.server.SimpleHTTPRequestHandler):
    def __init__(s, *a, **k): super().__init__(*a, directory=str(WEB), **k)
    def log_message(s, *a): pass
    def out(s, obj, code=200):
        b = json.dumps(obj).encode(); s.send_response(code)
        s.send_header("Content-Type", "application/json"); s.send_header("X-Served-By", "EXWEB01"); s.send_header("Content-Length", len(b)); s.end_headers(); s.wfile.write(b)
    def do_GET(s): s.api() if s.path.startswith("/api.ashx") else super().do_GET()
    def do_POST(s): s.api()
    def api(s):
        q = urllib.parse.parse_qs(urllib.parse.urlparse(s.path).query); a = q.get("a", [""])[0]
        body = json.loads(s.rfile.read(int(s.headers.get("Content-Length") or 0)) or b"{}") if s.command == "POST" else {}
        try: s.out(getattr(s, "a_" + a)(q, body))
        except PermissionError as e: s.out({"error": str(e)}, 403)
    def a_me(s, q, b): return dict(user=USER, isAdmin=ADMIN, server="EXWEB01", sql="EXSQL01", mode=SET["mode"], openExams=SET["open"], resultsPublished=SET["pub"])
    def a_exams(s, q, b):
        res = []
        for c, e in EXAMS.items():
            doms = {}
            for x in QS.values():
                if x["exam"] == c: doms[x["domain"]] = doms.get(x["domain"], 0) + 1
            act = next((k for k, t in ATT.items() if t["exam"] == c and t["mode"] == "E" and not t["sub"]), None)
            res.append(dict(e, domains=[dict(Domain=d, Questions=n) for d, n in doms.items()], open=SET["mode"] != "EXAM" or c in SET["open"],
                            activeAttempt=act, mistakes=len(mistakes(c)), officialDone=False))
        return dict(mode=SET["mode"], exams=res)
    def a_start(s, q, b):
        c, m, d = b["exam"], b.get("mode", "E"), b.get("domain") or None
        if m == "E": ids = rnd.sample([k for k, x in QS.items() if x["exam"] == c], EXAMS[c]["QuestionCount"])
        elif m == "P": ids = [k for k, x in QS.items() if x["exam"] == c and (not d or x["domain"] == d)]
        else: ids = mistakes(c)
        i = str(uuid.uuid4())
        ATT[i] = dict(exam=c, mode=m, domain=d, ids=ids, start=now(), dl=now() + datetime.timedelta(minutes=EXAMS[c]["DurationMin"]) if m == "E" else None, sub=None, score=None, off=SET["mode"] == "EXAM", user=USER)
        return dict(id=i)
    def a_attempt(s, q, b):
        i = q["id"][0]; t = ATT[i]
        return dict(AttemptId=i, ExamCode=t["exam"], Mode=t["mode"], Domain=t["domain"], DeadlineAt=iso(t["dl"]), SubmittedAt=iso(t["sub"]), IsOfficial=t["off"], now=iso(now()),
                    questions=[dict(id=k, domain=QS[k]["domain"], kind=QS[k]["kind"], stem=QS[k]["stem"], options=QS[k]["options"]) for k in t["ids"]],
                    answers={str(k): dict(sel=a["sel"], flag=a["flag"]) for (aid, k), a in ANS.items() if aid == i})
    def a_save(s, q, b):
        t = ATT[b["id"]]; x = QS[b["q"]]; ok = sorted(b["sel"]) == x["correct"]
        ANS[(b["id"], b["q"])] = dict(sel=b["sel"], flag=b.get("flag", False), ok=ok, at=now())
        r = dict(ok=True, server="EXWEB02", sql="EXSQL01", savedAt=iso(now()))
        if t["mode"] != "E" and b["sel"]: r["feedback"] = dict(correct=ok, answer=x["correct"], explanation=x["ex"])
        return r
    def a_submit(s, q, b):
        t = ATT[b["id"]]; t["sub"] = now()
        t["score"] = round(100 * sum(1 for k in t["ids"] if ANS.get((b["id"], k), {}).get("ok")) / len(t["ids"])); return dict(ok=True)
    def a_result(s, q, b):
        i = q["id"][0]; t = ATT[i]; doms = {}; rev = []
        for k in t["ids"]:
            a = ANS.get((i, k)); ok = bool(a and a["ok"]); d = QS[k]["domain"]; doms.setdefault(d, [0, 0]); doms[d][1] += 1; doms[d][0] += ok
            rev.append(dict(domain=d, kind=QS[k]["kind"], stem=QS[k]["stem"], options=QS[k]["options"], answer=QS[k]["correct"], sel=a["sel"] if a else [], correct=ok, explanation=QS[k]["ex"]))
        return dict(exam=t["exam"], title=EXAMS[t["exam"]]["Title"], mode=t["mode"], official=t["off"], score=t["score"], pass_=0, **{"pass": EXAMS[t["exam"]]["PassPercent"]},
                    domains=[dict(domain=d, correct=v[0], total=v[1]) for d, v in doms.items()], review=rev)
    def a_progress(s, q, b):
        c = q["exam"][0]; last = {}
        for (aid, k), a in sorted(ANS.items(), key=lambda kv: kv[1]["at"]):
            if ATT[aid]["exam"] == c: last[k] = "ok" if a["ok"] else "bad"
        return dict(cells=[dict(QuestionId=k, Domain=x["domain"], Status=last.get(k)) for k, x in QS.items() if x["exam"] == c],
                    history=[dict(Id=i, Mode=t["mode"], Domain=t["domain"], IsOfficial=t["off"], StartedAt=iso(t["start"]), SubmittedAt=iso(t["sub"]), ScorePercent=t["score"]) for i, t in ATT.items() if t["exam"] == c and t["sub"]])
    def a_admin(s, q, b):
        return dict(mode=SET["mode"], openExams=SET["open"], resultsPublished=SET["pub"], exams=[dict(ExamCode=c, Title=e["Title"]) for c, e in EXAMS.items()],
                    live=[dict(UserName="lucas.d@eubs.ch", ExamCode="AZ-802", IsOfficial=True, StartedAt=iso(now()), DeadlineAt=iso(now() + datetime.timedelta(minutes=30)), Answered=7, Total=16, LastSave=iso(now()), LastServer="EXWEB02")],
                    official=[dict(UserName="emma.v@eubs.ch", ExamCode="CLF-C02", SubmittedAt=iso(now()), ScorePercent=81, PassPercent=70)],
                    students=[dict(UserName=USER, ExamCode="AZ-802", Attempts=3, BestExam=75, Accuracy=68, LastActivity=iso(now()))],
                    missed=[dict(ExamCode="AZ-802", Domain=QS[12]["domain"], Stem=QS[12]["stem"], Answers=9, Wrong=6)])
    def a_settings(s, q, b): SET.update(mode=b["mode"], open=b["openExams"], pub=b["resultsPublished"]); return dict(ok=True)

if __name__ == "__main__":
    http.server.ThreadingHTTPServer(("127.0.0.1", 8088), H).serve_forever()
