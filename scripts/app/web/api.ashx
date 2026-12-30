<%@ WebHandler Language="C#" Class="ExamHubApi" %>
// =====================================================================
// EU ExamHub - API (classic ASP.NET handler, compiled by IIS on first use)
// The browser page (index.html) calls:  api.ashx?a=<action>
// Identity comes from IIS Windows authentication (Kerberos). From outside,
// Microsoft Entra application proxy signs the student in with Microsoft 365
// and passes the identity to IIS with Kerberos constrained delegation (KCD).
// =====================================================================
using System;
using System.Collections;
using System.Collections.Generic;
using System.Collections.Concurrent;
using System.Configuration;
using System.Data;
using System.Data.SqlClient;
using System.IO;
using System.Linq;
using System.Threading;
using System.Web;
using System.Web.Script.Serialization;

public class ExamHubApi : IHttpHandler
{
    public bool IsReusable { get { return true; } }

    static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = 8 * 1024 * 1024 };
    static readonly ConcurrentDictionary<string, string> UpnCache = new ConcurrentDictionary<string, string>();

    class ApiError : Exception { public int Code; public ApiError(int code, string msg) : base(msg) { Code = code; } }

    HttpContext Ctx;
    string User;      // UPN, e.g. sara.m@eubs.ch
    bool IsAdmin;

    public void ProcessRequest(HttpContext ctx)
    {
        Ctx = ctx;
        ctx.Response.ContentType = "application/json";
        ctx.Response.Cache.SetCacheability(HttpCacheability.NoCache);
        ctx.Response.AppendHeader("X-Served-By", Environment.MachineName);
        object result;
        try
        {
            if (ctx.User == null || !ctx.User.Identity.IsAuthenticated) throw new ApiError(401, "Not signed in.");
            User = ResolveUpn(ctx.User.Identity.Name);
            string group = ConfigurationManager.AppSettings["AdminGroup"] ?? @"CORP\ExamHub-Teachers";
            IsAdmin = ctx.User.IsInRole(group);

            string a = ctx.Request.QueryString["a"] ?? "";
            bool post = ctx.Request.HttpMethod == "POST";
            // Simple CSRF protection: our page always sends this header; a form on another site cannot.
            if (post && ctx.Request.Headers["X-ExamHub"] != "1") throw new ApiError(403, "Missing request header.");
            var body = post ? ReadBody() : new Dictionary<string, object>();

            switch (a)
            {
                case "me":       result = Me(); break;
                case "exams":    result = Exams(); break;
                case "start":    Need(post); result = Start(body); break;
                case "attempt":  result = Attempt(Guid.Parse(ctx.Request.QueryString["id"])); break;
                case "save":     Need(post); result = Save(body); break;
                case "submit":   Need(post); result = Submit(body); break;
                case "result":   result = Result(Guid.Parse(ctx.Request.QueryString["id"])); break;
                case "progress": result = Progress(ctx.Request.QueryString["exam"]); break;
                case "admin":    NeedAdmin(); result = Admin(); break;
                case "settings": Need(post); NeedAdmin(); result = SaveSettings(body); break;
                default: throw new ApiError(404, "Unknown action.");
            }
        }
        catch (ApiError e) { ctx.Response.StatusCode = e.Code; result = Err(e.Message); }
        catch (SqlException e) { ctx.Response.StatusCode = 503; result = Err("Database unavailable, retrying. (" + e.Number + ")"); }
        catch (FormatException) { ctx.Response.StatusCode = 400; result = Err("Bad request."); }
        catch (Exception e) { ctx.Response.StatusCode = 500; result = Err("Server error: " + e.Message); }
        ctx.Response.Write(Json.Serialize(result));
    }

    static Dictionary<string, object> Err(string m) { return new Dictionary<string, object> { { "error", m }, { "server", Environment.MachineName } }; }
    static void Need(bool post) { if (!post) throw new ApiError(405, "Use POST."); }
    void NeedAdmin() { if (!IsAdmin) throw new ApiError(403, "Exam Office only."); }

    Dictionary<string, object> ReadBody()
    {
        using (var r = new StreamReader(Ctx.Request.InputStream))
        {
            string s = r.ReadToEnd();
            return string.IsNullOrWhiteSpace(s) ? new Dictionary<string, object>() : Json.Deserialize<Dictionary<string, object>>(s);
        }
    }

    // ---------------------------------------------------------------- identity
    // Windows gives CORP\sara.m ; students are tracked by their UPN (sign-in address).
    static string ResolveUpn(string windowsName)
    {
        return UpnCache.GetOrAdd(windowsName, n =>
        {
            try
            {
                using (var pc = new System.DirectoryServices.AccountManagement.PrincipalContext(System.DirectoryServices.AccountManagement.ContextType.Domain))
                using (var up = System.DirectoryServices.AccountManagement.UserPrincipal.FindByIdentity(pc, n))
                    if (up != null && !string.IsNullOrEmpty(up.UserPrincipalName)) return up.UserPrincipalName.ToLowerInvariant();
            }
            catch { /* AD unreachable: fall back to the Windows name */ }
            return n.ToLowerInvariant();
        });
    }

    // ---------------------------------------------------------------- database
    static string ConnStr { get { return ConfigurationManager.ConnectionStrings["ExamHub"].ConnectionString; } }

    // During an Always On failover the listener is unreachable for a few seconds:
    // retry instead of failing, so the student never sees an error for a short outage.
    static T Db<T>(Func<SqlConnection, T> work)
    {
        for (int attempt = 1; ; attempt++)
        {
            try
            {
                using (var cn = new SqlConnection(ConnStr)) { cn.Open(); return work(cn); }
            }
            catch (SqlException)
            {
                if (attempt >= 6) throw;
                SqlConnection.ClearAllPools();
                Thread.Sleep(2000);
            }
        }
    }

    static SqlCommand Cmd(SqlConnection cn, string sql, params object[] nameValues)
    {
        var c = new SqlCommand(sql, cn);
        for (int i = 0; i < nameValues.Length; i += 2) c.Parameters.AddWithValue((string)nameValues[i], nameValues[i + 1] ?? DBNull.Value);
        return c;
    }

    static List<Dictionary<string, object>> Rows(SqlCommand c)
    {
        var list = new List<Dictionary<string, object>>();
        using (var r = c.ExecuteReader())
            while (r.Read())
            {
                var d = new Dictionary<string, object>();
                for (int i = 0; i < r.FieldCount; i++)
                {
                    object v = r.IsDBNull(i) ? null : r.GetValue(i);
                    if (v is DateTime) v = Iso((DateTime)v);
                    if (v is Guid) v = v.ToString();
                    d[r.GetName(i)] = v;
                }
                list.Add(d);
            }
        return list;
    }

    static string Iso(DateTime utc) { return DateTime.SpecifyKind(utc, DateTimeKind.Utc).ToString("yyyy-MM-ddTHH:mm:ssZ"); }
    static List<int> Ints(object o) { var l = new List<int>(); var e = o as IEnumerable; if (e != null && !(o is string)) foreach (var x in e) l.Add(Convert.ToInt32(x)); return l; }
    static List<int> IntsJson(string s) { return Ints(Json.DeserializeObject(s)); }
    static List<string> StrsJson(string s) { var l = new List<string>(); foreach (var x in (IEnumerable)Json.DeserializeObject(s)) l.Add(Convert.ToString(x)); return l; }
    static bool SameSet(List<int> a, List<int> b) { return a.Count == b.Count && !a.Except(b).Any(); }

    class AppSettings { public string Mode; public List<string> Open; public bool Published; }
    static AppSettings LoadSettings(SqlConnection cn)
    {
        var s = new AppSettings { Mode = "TRAINING", Open = new List<string>(), Published = false };
        foreach (var r in Rows(Cmd(cn, "SELECT Name, Value FROM dbo.Settings")))
        {
            string n = (string)r["Name"], v = (string)r["Value"];
            if (n == "AppMode") s.Mode = v;
            else if (n == "OpenExams") s.Open = StrsJson(v);
            else if (n == "ResultsPublished") s.Published = v == "1";
        }
        return s;
    }

    // ---------------------------------------------------------------- actions
    object Me()
    {
        return Db(cn =>
        {
            var s = LoadSettings(cn);
            string sqlServer = Convert.ToString(Cmd(cn, "SELECT @@SERVERNAME").ExecuteScalar());
            return new Dictionary<string, object> {
                { "user", User }, { "isAdmin", IsAdmin }, { "server", Environment.MachineName }, { "sql", sqlServer },
                { "mode", s.Mode }, { "openExams", s.Open }, { "resultsPublished", s.Published } };
        });
    }

    object Exams()
    {
        return Db(cn =>
        {
            var s = LoadSettings(cn);
            var exams = Rows(Cmd(cn, "SELECT ExamCode, Title, Vendor, DurationMin, QuestionCount, PassPercent FROM dbo.Exams ORDER BY Vendor DESC"));
            foreach (var e in exams)
            {
                string code = (string)e["ExamCode"];
                e["domains"] = Rows(Cmd(cn, "SELECT Domain, COUNT(*) AS Questions FROM dbo.Questions WHERE ExamCode=@e GROUP BY Domain ORDER BY MIN(QuestionId)", "@e", code));
                e["open"] = s.Mode != "EXAM" || s.Open.Contains(code);
                e["activeAttempt"] = Cmd(cn, "SELECT TOP 1 CONVERT(nvarchar(36),AttemptId) FROM dbo.Attempts WHERE UserName=@u AND ExamCode=@e AND Mode='E' AND SubmittedAt IS NULL AND IsOfficial=@o AND DeadlineAt > SYSUTCDATETIME() ORDER BY StartedAt DESC",
                    "@u", User, "@e", code, "@o", s.Mode == "EXAM").ExecuteScalar();
                e["mistakes"] = Cmd(cn, MistakesSql("COUNT(*)"), "@u", User, "@e", code).ExecuteScalar();
                e["officialDone"] = s.Mode == "EXAM" && (int)Cmd(cn, "SELECT COUNT(*) FROM dbo.Attempts WHERE UserName=@u AND ExamCode=@e AND IsOfficial=1 AND SubmittedAt IS NOT NULL", "@u", User, "@e", code).ExecuteScalar() > 0;
            }
            return new Dictionary<string, object> { { "mode", s.Mode }, { "exams", exams } };
        });
    }

    // Questions whose LATEST answer by this student is wrong = "my mistakes".
    static string MistakesSql(string select)
    {
        return "WITH last AS (SELECT a.QuestionId, a.IsCorrect, ROW_NUMBER() OVER (PARTITION BY a.QuestionId ORDER BY a.SavedAt DESC) rn " +
               "FROM dbo.Answers a JOIN dbo.Attempts t ON t.AttemptId=a.AttemptId JOIN dbo.Questions q ON q.QuestionId=a.QuestionId " +
               "WHERE t.UserName=@u AND q.ExamCode=@e AND (t.SubmittedAt IS NOT NULL OR t.Mode<>'E')) " +
               "SELECT " + select + " FROM last WHERE rn=1 AND IsCorrect=0";
    }

    object Start(Dictionary<string, object> b)
    {
        string exam = Convert.ToString(b["exam"]);
        string mode = b.ContainsKey("mode") ? Convert.ToString(b["mode"]) : "E";
        string domain = b.ContainsKey("domain") ? Convert.ToString(b["domain"]) : null;
        if (string.IsNullOrEmpty(domain)) domain = null;
        if (mode != "E" && mode != "P" && mode != "R") throw new ApiError(400, "Unknown mode.");

        return Db(cn =>
        {
            var s = LoadSettings(cn);
            bool official = s.Mode == "EXAM";
            if (official)
            {
                if (mode != "E") throw new ApiError(403, "Exam mode is on: only official exams can be started.");
                if (!s.Open.Contains(exam)) throw new ApiError(403, "This exam is not open today.");
                if ((int)Cmd(cn, "SELECT COUNT(*) FROM dbo.Attempts WHERE UserName=@u AND ExamCode=@e AND IsOfficial=1 AND SubmittedAt IS NOT NULL", "@u", User, "@e", exam).ExecuteScalar() > 0)
                    throw new ApiError(403, "You already submitted this official exam.");
            }
            var ex = Rows(Cmd(cn, "SELECT DurationMin, QuestionCount FROM dbo.Exams WHERE ExamCode=@e", "@e", exam));
            if (ex.Count == 0) throw new ApiError(404, "Unknown exam.");

            if (mode == "E")   // resume an unfinished exam instead of starting a second one
            {
                object open = Cmd(cn, "SELECT TOP 1 AttemptId FROM dbo.Attempts WHERE UserName=@u AND ExamCode=@e AND Mode='E' AND SubmittedAt IS NULL AND IsOfficial=@o AND DeadlineAt > SYSUTCDATETIME() ORDER BY StartedAt DESC",
                                  "@u", User, "@e", exam, "@o", official).ExecuteScalar();
                if (open != null) return new Dictionary<string, object> { { "id", open.ToString() }, { "resumed", true } };
            }

            List<int> ids;
            if (mode == "E")
                ids = Rows(Cmd(cn, "SELECT TOP (@n) QuestionId FROM dbo.Questions WHERE ExamCode=@e ORDER BY NEWID()", "@n", ex[0]["QuestionCount"], "@e", exam)).Select(r => (int)r["QuestionId"]).ToList();
            else if (mode == "P")
                ids = Rows(Cmd(cn, "SELECT QuestionId FROM dbo.Questions WHERE ExamCode=@e AND (@d IS NULL OR Domain=@d) ORDER BY NEWID()", "@e", exam, "@d", domain)).Select(r => (int)r["QuestionId"]).ToList();
            else
                ids = Rows(Cmd(cn, MistakesSql("QuestionId"), "@u", User, "@e", exam)).Select(r => (int)r["QuestionId"]).ToList();
            if (ids.Count == 0) throw new ApiError(409, mode == "R" ? "No mistakes to review: well done!" : "No questions found.");

            object deadline = mode == "E" ? (object)DateTime.UtcNow.AddMinutes((int)ex[0]["DurationMin"]) : null;
            var id = Guid.NewGuid();
            Cmd(cn, "INSERT dbo.Attempts(AttemptId,UserName,ExamCode,Mode,Domain,QuestionIdsJson,DeadlineAt,IsOfficial,StartedOnServer) VALUES (@id,@u,@e,@m,@d,@q,@dl,@o,@srv)",
                "@id", id, "@u", User, "@e", exam, "@m", mode, "@d", domain, "@q", Json.Serialize(ids), "@dl", deadline, "@o", official, "@srv", Environment.MachineName).ExecuteNonQuery();
            return new Dictionary<string, object> { { "id", id.ToString() }, { "resumed", false } };
        });
    }

    Dictionary<string, object> LoadAttempt(SqlConnection cn, Guid id)
    {
        var rows = Rows(Cmd(cn, "SELECT AttemptId, UserName, ExamCode, Mode, Domain, QuestionIdsJson, StartedAt, DeadlineAt, SubmittedAt, ScorePercent, IsOfficial FROM dbo.Attempts WHERE AttemptId=@id", "@id", id));
        if (rows.Count == 0) throw new ApiError(404, "Attempt not found.");
        var t = rows[0];
        if ((string)t["UserName"] != User && !IsAdmin) throw new ApiError(403, "This is not your attempt.");
        return t;
    }

    // In EXAM mode a student may only open official attempts: no old practice, no old results.
    void LockToOfficial(SqlConnection cn, Dictionary<string, object> t)
    {
        if (!IsAdmin && LoadSettings(cn).Mode == "EXAM" && !Convert.ToBoolean(t["IsOfficial"]))
            throw new ApiError(403, "Exam mode is on: only the official exam is available.");
    }

    object Attempt(Guid id)
    {
        return Db(cn =>
        {
            var t = LoadAttempt(cn, id);
            LockToOfficial(cn, t);
            var ids = IntsJson((string)t["QuestionIdsJson"]);
            var qs = Rows(Cmd(cn, "SELECT QuestionId, Domain, Kind, Stem, OptionsJson FROM dbo.Questions WHERE QuestionId IN (SELECT CAST(value AS int) FROM OPENJSON(@ids))", "@ids", (string)t["QuestionIdsJson"]))
                     .ToDictionary(q => (int)q["QuestionId"]);
            var list = new List<object>();
            foreach (int q in ids)
            {
                var r = qs[q];
                list.Add(new Dictionary<string, object> { { "id", q }, { "domain", r["Domain"] }, { "kind", r["Kind"] }, { "stem", r["Stem"] }, { "options", StrsJson((string)r["OptionsJson"]) } });
            }
            var answers = new Dictionary<string, object>();
            foreach (var r in Rows(Cmd(cn, "SELECT QuestionId, SelectedJson, Flagged FROM dbo.Answers WHERE AttemptId=@id", "@id", id)))
                answers[r["QuestionId"].ToString()] = new Dictionary<string, object> { { "sel", IntsJson((string)r["SelectedJson"]) }, { "flag", r["Flagged"] } };
            t.Remove("QuestionIdsJson");
            t["questions"] = list; t["answers"] = answers; t["now"] = Iso(DateTime.UtcNow);
            return t;
        });
    }

    object Save(Dictionary<string, object> b)
    {
        var id = Guid.Parse(Convert.ToString(b["id"]));
        int q = Convert.ToInt32(b["q"]);
        var sel = Ints(b["sel"]);
        bool flag = b.ContainsKey("flag") && Convert.ToBoolean(b["flag"]);
        return Db(cn =>
        {
            var t = LoadAttempt(cn, id);
            if ((string)t["UserName"] != User) throw new ApiError(403, "Only the student can answer.");
            if (t["SubmittedAt"] != null) throw new ApiError(409, "This attempt is already submitted.");
            if (t["DeadlineAt"] != null && DateTime.UtcNow > DateTime.Parse((string)t["DeadlineAt"]).ToUniversalTime().AddSeconds(30))
                throw new ApiError(409, "Time is up.");
            if (!IntsJson((string)t["QuestionIdsJson"]).Contains(q)) throw new ApiError(400, "Question not in this attempt.");
            var qr = Rows(Cmd(cn, "SELECT CorrectJson, Explanation FROM dbo.Questions WHERE QuestionId=@q", "@q", q))[0];
            var correct = IntsJson((string)qr["CorrectJson"]);
            bool ok = SameSet(sel, correct);
            Cmd(cn, @"MERGE dbo.Answers AS d USING (SELECT @id AS AttemptId, @q AS QuestionId) AS s
                      ON d.AttemptId=s.AttemptId AND d.QuestionId=s.QuestionId
                      WHEN MATCHED THEN UPDATE SET SelectedJson=@sel, IsCorrect=@ok, Flagged=@f, SavedAt=SYSUTCDATETIME(), SavedBy=@srv
                      WHEN NOT MATCHED THEN INSERT (AttemptId,QuestionId,SelectedJson,IsCorrect,Flagged,SavedBy) VALUES (@id,@q,@sel,@ok,@f,@srv);",
                "@id", id, "@q", q, "@sel", Json.Serialize(sel), "@ok", ok, "@f", flag, "@srv", Environment.MachineName).ExecuteNonQuery();
            // @@SERVERNAME shows which SQL replica is primary right now (watch it change after a failover)
            var res = new Dictionary<string, object> { { "ok", true }, { "server", Environment.MachineName }, { "sql", Convert.ToString(Cmd(cn, "SELECT @@SERVERNAME").ExecuteScalar()) }, { "savedAt", Iso(DateTime.UtcNow) } };
            // Instant feedback only in practice / review modes, never during an exam.
            if ((string)t["Mode"] != "E" && sel.Count > 0)
                res["feedback"] = new Dictionary<string, object> { { "correct", ok }, { "answer", correct }, { "explanation", qr["Explanation"] } };
            return res;
        });
    }

    object Submit(Dictionary<string, object> b)
    {
        var id = Guid.Parse(Convert.ToString(b["id"]));
        return Db(cn =>
        {
            var t = LoadAttempt(cn, id);
            if ((string)t["UserName"] != User) throw new ApiError(403, "Only the student can submit.");
            if (t["SubmittedAt"] == null)
            {
                int total = IntsJson((string)t["QuestionIdsJson"]).Count;
                int good = (int)Cmd(cn, "SELECT COUNT(*) FROM dbo.Answers WHERE AttemptId=@id AND IsCorrect=1", "@id", id).ExecuteScalar();
                int pct = total == 0 ? 0 : (int)Math.Round(100.0 * good / total);
                Cmd(cn, "UPDATE dbo.Attempts SET SubmittedAt=SYSUTCDATETIME(), ScorePercent=@p WHERE AttemptId=@id AND SubmittedAt IS NULL", "@p", pct, "@id", id).ExecuteNonQuery();
            }
            return new Dictionary<string, object> { { "ok", true } };
        });
    }

    object Result(Guid id)
    {
        return Db(cn =>
        {
            var t = LoadAttempt(cn, id);
            if (t["SubmittedAt"] == null) throw new ApiError(409, "Not submitted yet.");
            LockToOfficial(cn, t);
            var s = LoadSettings(cn);
            if (Convert.ToBoolean(t["IsOfficial"]) && !s.Published && !IsAdmin)
                return new Dictionary<string, object> { { "pending", true }, { "exam", t["ExamCode"] } };

            var ex = Rows(Cmd(cn, "SELECT Title, PassPercent FROM dbo.Exams WHERE ExamCode=@e", "@e", t["ExamCode"]))[0];
            var ids = IntsJson((string)t["QuestionIdsJson"]);
            var q = Rows(Cmd(cn, @"SELECT q.QuestionId, q.Domain, q.Kind, q.Stem, q.OptionsJson, q.CorrectJson, q.Explanation, a.SelectedJson, ISNULL(a.IsCorrect,0) AS IsCorrect
                                   FROM dbo.Questions q LEFT JOIN dbo.Answers a ON a.QuestionId=q.QuestionId AND a.AttemptId=@id
                                   WHERE q.QuestionId IN (SELECT CAST(value AS int) FROM OPENJSON(@ids))", "@id", id, "@ids", Json.Serialize(ids))).ToDictionary(r => (int)r["QuestionId"]);
            var domains = new Dictionary<string, int[]>();
            var review = new List<object>();
            foreach (int qid in ids)
            {
                var r = q[qid]; string d = (string)r["Domain"]; bool ok = Convert.ToBoolean(r["IsCorrect"]);
                if (!domains.ContainsKey(d)) domains[d] = new int[2];
                domains[d][1]++; if (ok) domains[d][0]++;
                review.Add(new Dictionary<string, object> { { "domain", d }, { "kind", r["Kind"] }, { "stem", r["Stem"] }, { "options", StrsJson((string)r["OptionsJson"]) },
                    { "answer", IntsJson((string)r["CorrectJson"]) }, { "sel", r["SelectedJson"] == null ? new List<int>() : IntsJson((string)r["SelectedJson"]) },
                    { "correct", ok }, { "explanation", r["Explanation"] } });
            }
            return new Dictionary<string, object> {
                { "exam", t["ExamCode"] }, { "title", ex["Title"] }, { "mode", t["Mode"] }, { "official", t["IsOfficial"] },
                { "score", t["ScorePercent"] }, { "pass", ex["PassPercent"] },
                { "domains", domains.Select(kv => new Dictionary<string, object> { { "domain", kv.Key }, { "correct", kv.Value[0] }, { "total", kv.Value[1] } }).ToList() },
                { "review", review } };
        });
    }

    object Progress(string exam)
    {
        return Db(cn =>
        {
            var s = LoadSettings(cn);
            if (s.Mode == "EXAM" && !IsAdmin) throw new ApiError(403, "Not available while exam mode is on.");
            // Latest result per question for this student: ok / bad / new
            var cells = Rows(Cmd(cn, @"SELECT q.QuestionId, q.Domain,
                    (SELECT TOP 1 CASE WHEN a.IsCorrect=1 THEN 'ok' ELSE 'bad' END FROM dbo.Answers a JOIN dbo.Attempts t ON t.AttemptId=a.AttemptId
                     WHERE a.QuestionId=q.QuestionId AND t.UserName=@u AND (t.SubmittedAt IS NOT NULL OR t.Mode<>'E') ORDER BY a.SavedAt DESC) AS Status
                    FROM dbo.Questions q WHERE q.ExamCode=@e ORDER BY q.QuestionId", "@u", User, "@e", exam));
            var hist = Rows(Cmd(cn, @"SELECT CONVERT(nvarchar(36),AttemptId) AS Id, Mode, Domain, IsOfficial, StartedAt, SubmittedAt,
                    CASE WHEN IsOfficial=1 AND @pub=0 THEN NULL ELSE ScorePercent END AS ScorePercent
                    FROM dbo.Attempts WHERE UserName=@u AND ExamCode=@e AND SubmittedAt IS NOT NULL ORDER BY StartedAt DESC", "@u", User, "@e", exam, "@pub", s.Published || IsAdmin));
            return new Dictionary<string, object> { { "cells", cells }, { "history", hist } };
        });
    }

    object Admin()
    {
        return Db(cn =>
        {
            var s = LoadSettings(cn);
            return new Dictionary<string, object> {
                { "mode", s.Mode }, { "openExams", s.Open }, { "resultsPublished", s.Published },
                { "exams", Rows(Cmd(cn, "SELECT ExamCode, Title FROM dbo.Exams ORDER BY Vendor DESC")) },
                // Live view: exams in progress right now
                { "live", Rows(Cmd(cn, @"SELECT t.UserName, t.ExamCode, t.IsOfficial, t.StartedAt, t.DeadlineAt,
                        (SELECT COUNT(*) FROM dbo.Answers a WHERE a.AttemptId=t.AttemptId) AS Answered,
                        (SELECT COUNT(*) FROM OPENJSON(t.QuestionIdsJson)) AS Total,
                        (SELECT MAX(SavedAt) FROM dbo.Answers a WHERE a.AttemptId=t.AttemptId) AS LastSave,
                        (SELECT TOP 1 SavedBy FROM dbo.Answers a WHERE a.AttemptId=t.AttemptId ORDER BY SavedAt DESC) AS LastServer
                        FROM dbo.Attempts t WHERE t.Mode='E' AND t.SubmittedAt IS NULL AND t.DeadlineAt > SYSUTCDATETIME() ORDER BY t.StartedAt")) },
                // Official results (for the Exam Office)
                { "official", Rows(Cmd(cn, @"SELECT t.UserName, t.ExamCode, t.SubmittedAt, t.ScorePercent, e.PassPercent
                        FROM dbo.Attempts t JOIN dbo.Exams e ON e.ExamCode=t.ExamCode WHERE t.IsOfficial=1 AND t.SubmittedAt IS NOT NULL ORDER BY t.SubmittedAt DESC")) },
                // Every student's training activity
                { "students", Rows(Cmd(cn, @"SELECT t.UserName, t.ExamCode, COUNT(DISTINCT t.AttemptId) AS Attempts,
                        MAX(CASE WHEN t.Mode='E' THEN t.ScorePercent END) AS BestExam,
                        CAST(ROUND(100.0*SUM(CAST(a.IsCorrect AS int))/NULLIF(COUNT(a.QuestionId),0),0) AS int) AS Accuracy,
                        MAX(t.StartedAt) AS LastActivity
                        FROM dbo.Attempts t LEFT JOIN dbo.Answers a ON a.AttemptId=t.AttemptId
                        WHERE t.IsOfficial=0 GROUP BY t.UserName, t.ExamCode ORDER BY t.UserName")) },
                // Most-missed questions: where to focus teaching
                { "missed", Rows(Cmd(cn, @"SELECT TOP 10 q.ExamCode, q.Domain, q.Stem, COUNT(*) AS Answers, SUM(CASE WHEN a.IsCorrect=0 THEN 1 ELSE 0 END) AS Wrong
                        FROM dbo.Answers a JOIN dbo.Questions q ON q.QuestionId=a.QuestionId
                        GROUP BY q.QuestionId, q.ExamCode, q.Domain, q.Stem HAVING COUNT(*) >= 1
                        ORDER BY 1.0*SUM(CASE WHEN a.IsCorrect=0 THEN 1 ELSE 0 END)/COUNT(*) DESC, COUNT(*) DESC")) } };
        });
    }

    object SaveSettings(Dictionary<string, object> b)
    {
        string mode = Convert.ToString(b["mode"]);
        if (mode != "TRAINING" && mode != "EXAM") throw new ApiError(400, "Mode must be TRAINING or EXAM.");
        var open = new List<string>(); foreach (var x in (IEnumerable)b["openExams"]) open.Add(Convert.ToString(x));
        bool pub = Convert.ToBoolean(b["resultsPublished"]);
        return Db(cn =>
        {
            foreach (var kv in new[] { new[] { "AppMode", mode }, new[] { "OpenExams", Json.Serialize(open) }, new[] { "ResultsPublished", pub ? "1" : "0" } })
                Cmd(cn, "UPDATE dbo.Settings SET Value=@v, ChangedBy=@u, ChangedAt=SYSUTCDATETIME() WHERE Name=@n", "@v", kv[1], "@u", User, "@n", kv[0]).ExecuteNonQuery();
            return new Dictionary<string, object> { { "ok", true } };
        });
    }
}
