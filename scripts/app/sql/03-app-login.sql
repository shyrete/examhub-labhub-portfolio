/* =====================================================================
   EU ExamHub - 03 - Application login on the SECONDARY replica
   Run on: EXSQL02, from ADMIN01, AFTER ExamHub has joined the
   availability group:
     Invoke-Sqlcmd -ServerInstance EXSQL02 -TrustServerCertificate `
       -InputFile .\03-app-login.sql -Variable 'AppAccount=CORP\gmsaExamHub$'
   Why: the database (and its user) is replicated by the availability
   group, but LOGINS live in master, which is NOT replicated.
   A Windows login has the same SID on every server (it comes from AD),
   so the replicated database user maps to it automatically.
   Without this login, the app fails as soon as EXSQL02 becomes primary.
   ===================================================================== */
USE master;
GO
IF SUSER_ID(N'$(AppAccount)') IS NULL
    CREATE LOGIN [$(AppAccount)] FROM WINDOWS;
GO
PRINT 'Login $(AppAccount) ready on ' + @@SERVERNAME + '.';
