@echo off
cd /d %~dp0
call .venv\Scripts\activate
python -m app.migrate_auth_security
pause
