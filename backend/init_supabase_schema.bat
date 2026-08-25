@echo off
cd /d %~dp0
call .venv\Scripts\activate
python -m app.cloud_schema
pause
