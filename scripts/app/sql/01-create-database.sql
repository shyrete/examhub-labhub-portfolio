/* =====================================================================
   EU ExamHub - 01 - Create the database and tables
   Run on: EXSQL01 (the PRIMARY replica), from ADMIN01:
     Invoke-Sqlcmd -ServerInstance EXSQL01 -TrustServerCertificate `
       -InputFile .\01-create-database.sql -Variable 'AppAccount=CORP\gmsaExamHub$'
   AppAccount = the identity of the IIS application pool:
     plan A = gMSA  CORP\gmsaExamHub$  (must already exist in AD)
     plan B = domain service account  CORP\svc-examhub
   Then run 03-app-login.sql on EXSQL02 (the secondary replica).
   Why FULL recovery: a database must be in FULL recovery model, with a
   full backup, before it can join an Always On availability group.
   ===================================================================== */

IF DB_ID(N'ExamHub') IS NULL
    CREATE DATABASE ExamHub;
GO
ALTER DATABASE ExamHub SET RECOVERY FULL;
GO
USE ExamHub;
GO

/* Exams offered by ExamHub */
IF OBJECT_ID(N'dbo.Exams') IS NULL
CREATE TABLE dbo.Exams (
    ExamCode       nvarchar(20)  NOT NULL PRIMARY KEY,   -- e.g. AZ-802
    Title          nvarchar(200) NOT NULL,
    Vendor         nvarchar(50)  NOT NULL,
    DurationMin    int           NOT NULL,               -- time limit in minutes
    QuestionCount  int           NOT NULL,               -- questions drawn per attempt
    PassPercent    int           NOT NULL                -- pass mark, in %
);
GO

/* Question bank. OptionsJson = ["A text","B text",...]
   CorrectJson = zero-based indexes of the right options, e.g. [1] or [0,2]
   Kind: S = single answer, M = multiple answers */
IF OBJECT_ID(N'dbo.Questions') IS NULL
CREATE TABLE dbo.Questions (
    QuestionId   int IDENTITY(1,1) NOT NULL PRIMARY KEY,
    ExamCode     nvarchar(20)  NOT NULL REFERENCES dbo.Exams(ExamCode),
    Domain       nvarchar(100) NOT NULL,
    Kind         char(1)       NOT NULL CHECK (Kind IN ('S','M')),
    Stem         nvarchar(max) NOT NULL,
    OptionsJson  nvarchar(max) NOT NULL,
    CorrectJson  nvarchar(100) NOT NULL,
    Explanation  nvarchar(max) NULL
);
GO

/* One row per exam attempt. Deadline is stored on the server, so a
   student cannot cheat by changing the clock on the PC. */
IF OBJECT_ID(N'dbo.Attempts') IS NULL
CREATE TABLE dbo.Attempts (
    AttemptId        uniqueidentifier NOT NULL PRIMARY KEY DEFAULT NEWID(),
    UserName         nvarchar(256) NOT NULL,              -- the student's UPN (sign-in address), e.g. sara.m@eubs.ch
    ExamCode         nvarchar(20)  NOT NULL REFERENCES dbo.Exams(ExamCode),
    QuestionIdsJson  nvarchar(max) NOT NULL,              -- the random questions drawn, in order
    StartedAt        datetime2(0)  NOT NULL DEFAULT SYSUTCDATETIME(),
    Mode             char(1)       NOT NULL CHECK (Mode IN ('E','P','R')), -- E = exam simulation, P = practice, R = review my mistakes
    Domain           nvarchar(100) NULL,                  -- practice: one domain only (NULL = all)
    DeadlineAt       datetime2(0)  NULL,                  -- exam mode only
    SubmittedAt      datetime2(0)  NULL,
    ScorePercent     int           NULL,
    IsOfficial       bit           NOT NULL DEFAULT 0,    -- 1 = started while the app was in EXAM MODE
    StartedOnServer  nvarchar(64)  NULL                   -- which web server (EXWEB01/02) started it
);
GO
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_Attempts_User')
    CREATE INDEX IX_Attempts_User ON dbo.Attempts(UserName, SubmittedAt);
GO

/* App settings, changed from the admin page (Exam Office).
   AppMode  : TRAINING (all modes) or EXAM (official exams only)
   OpenExams: exams students may start in EXAM mode, e.g. ["AZ-802"]
   ResultsPublished: 0 = official scores hidden from students, 1 = visible */
IF OBJECT_ID(N'dbo.Settings') IS NULL
CREATE TABLE dbo.Settings (
    Name       nvarchar(50)  NOT NULL PRIMARY KEY,
    Value      nvarchar(400) NOT NULL,
    ChangedBy  nvarchar(256) NULL,
    ChangedAt  datetime2(0)  NOT NULL DEFAULT SYSUTCDATETIME()
);
GO
IF NOT EXISTS (SELECT 1 FROM dbo.Settings WHERE Name = N'AppMode')
    INSERT dbo.Settings(Name, Value) VALUES (N'AppMode', N'TRAINING'), (N'OpenExams', N'[]'), (N'ResultsPublished', N'0');
GO

/* Saved answers: one row per question per attempt.
   SavedBy records which web server saved it: useful to SHOW the NLB failover. */
IF OBJECT_ID(N'dbo.Answers') IS NULL
CREATE TABLE dbo.Answers (
    AttemptId     uniqueidentifier NOT NULL REFERENCES dbo.Attempts(AttemptId),
    QuestionId    int              NOT NULL REFERENCES dbo.Questions(QuestionId),
    SelectedJson  nvarchar(100)    NOT NULL,
    IsCorrect     bit              NOT NULL DEFAULT 0,   -- computed by the server, never by the browser
    Flagged       bit              NOT NULL DEFAULT 0,
    SavedAt       datetime2(0)     NOT NULL DEFAULT SYSUTCDATETIME(),
    SavedBy       nvarchar(64)     NULL,
    CONSTRAINT PK_Answers PRIMARY KEY (AttemptId, QuestionId)
);
GO

/* ---------------------------------------------------------------------
   Access for the web application.
   The IIS application pool runs as $(AppAccount), passed with -Variable
   (plan A: gMSA CORP\gmsaExamHub$ -> no password to manage).
   The account must exist in AD first, or CREATE LOGIN fails.
   WARNING: Logins live in master, NOT in the database: create this login on
   EVERY replica (EXSQL02: 03-app-login.sql), or the app fails after failover.
   --------------------------------------------------------------------- */
IF SUSER_ID(N'$(AppAccount)') IS NULL
    CREATE LOGIN [$(AppAccount)] FROM WINDOWS;
GO
IF USER_ID(N'$(AppAccount)') IS NULL
    CREATE USER [$(AppAccount)] FOR LOGIN [$(AppAccount)];
GO
ALTER ROLE db_datareader ADD MEMBER [$(AppAccount)];
ALTER ROLE db_datawriter ADD MEMBER [$(AppAccount)];
GO

PRINT 'ExamHub database ready. Next: run 02-seed-questions.sql, then take a FULL backup before adding it to the availability group.';
GO
