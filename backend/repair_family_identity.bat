@echo off
cd /d %~dp0
call .venv\Scripts\activate
python -m app.repair_family_identity
pause
