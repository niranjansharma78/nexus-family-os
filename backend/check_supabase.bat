@echo off
cd /d %~dp0
if not exist .venv\Scripts\python.exe python -m venv .venv
call .venv\Scripts\activate
python -m pip install -r requirements.txt
python -m app.check_cloud_db
pause
