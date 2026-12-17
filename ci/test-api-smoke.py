#!/usr/bin/env python3
import requests
import time
import sys
import os

# Configuration (from env)
CAPE_API_URL = os.environ.get("CAPE_API_URL", "http://127.0.0.1:8000")
TEST_FILE = "tests/fixtures/sample_test.py"

def submit_sample():
    print(f"[+] Submitting {TEST_FILE} to {CAPE_API_URL}...")
    with open(TEST_FILE, "rb") as f:
        files = {"file": f}
        # Assuming CAPE API structure: POST /tasks/create/file/
        response = requests.post(f"{CAPE_API_URL}/tasks/create/file/", files=files)
    
    if response.status_code != 200:
        print(f"[!] Submission failed: {response.text}")
        sys.exit(1)
        
    task_id = response.json().get("task_id")
    print(f"[+] Task ID: {task_id}")
    return task_id

def poll_task(task_id):
    print(f"[+] Polling task status...")
    for _ in range(30): # Poll for up to 5 minutes
        response = requests.get(f"{CAPE_API_URL}/tasks/view/{task_id}/")
        status = response.json().get("task", {}).get("status")
        print(f"    Status: {status}")
        if status == "reported":
            print(f"[+] Task finished successfully")
            return True
        time.sleep(10)
    return False

if __name__ == "__main__":
    # Create fixture
    os.makedirs("tests/fixtures", exist_ok=True)
    with open(TEST_FILE, "w") as f:
        f.write("print('smoke test')")
        
    task_id = submit_sample()
    if poll_task(task_id):
        print("[+] API Smoke Test PASSED")
    else:
        print("[!] API Smoke Test FAILED")
        sys.exit(1)
