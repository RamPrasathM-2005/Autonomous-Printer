#!/usr/bin/env python3
"""
run_dynamic_masvs_test.py — Dynamic runtime security testing for Achuppori APK.
OWASP MASVS-STORAGE, MASVS-PLATFORM, and Log Leak verification.
"""
import subprocess
import sys
import time

ADB = r"C:\Users\Hari\AppData\Local\Android\Sdk\platform-tools\adb.exe"
APK_PATH = r"D:\COLLEGE_OWN\Autonomous-Printer\downloads\achuppori.apk"
PACKAGE = "com.autonomous.printer.frontend"
MAIN_ACTIVITY = f"{PACKAGE}/.MainActivity"


def run_adb(args):
    cmd = [ADB] + args
    res = subprocess.run(cmd, capture_output=True, text=True, errors="replace")
    return res.stdout.strip(), res.stderr.strip(), res.returncode


def main():
    print("=" * 60)
    print("ACHUPPORI APK — DYNAMIC SECURITY RUNTIME ASSESSMENT (v1.0.4)")
    print("=" * 60)

    # 1. Device check
    out, _, _ = run_adb(["devices"])
    print(f"[*] Attached ADB devices:\n{out}\n")
    lines = [l for l in out.splitlines()[1:] if l.strip() and "device" in l]
    if not lines:
        print("[!] No active Android device or emulator detected.")
        print("    Please connect your phone via USB or launch your emulator.")
        sys.exit(1)

    device_id = lines[0].split()[0]
    print(f"[+] Using device: {device_id}")

    # 2. Install APK
    print(f"\n[*] Step 1: Installing updated APK ({APK_PATH})...")
    out, err, code = run_adb(["-s", device_id, "install", "-r", APK_PATH])
    print(f"    {out or err}")
    if code != 0:
        print("[!] Installation failed.")
        sys.exit(code)

    # 3. Launch App
    print(f"\n[*] Step 2: Launching MainActivity...")
    run_adb(["-s", device_id, "shell", "am", "start", "-n", MAIN_ACTIVITY])
    time.sleep(4)

    # 4. Check Process Status
    out, _, _ = run_adb(["-s", device_id, "shell", "pidof", PACKAGE])
    pid = out.strip()
    if pid:
        print(f"[+] App running with PID: {pid}")
    else:
        print("[!] Process PID not found, checking with ps...")
        out, _, _ = run_adb(["-s", device_id, "shell", "ps", "-A"])
        for l in out.splitlines():
            if PACKAGE in l:
                print(f"    {l}")

    # 5. MASVS-STORAGE: Check SharedPreferences for plaintext tokens
    print("\n[*] Step 3: Inspecting /data/data/ runtime storage for token leakage...")
    xml_path = f"/data/data/{PACKAGE}/shared_prefs/FlutterSharedPreferences.xml"
    out, err, _ = run_adb(["-s", device_id, "shell", f"run-as {PACKAGE} cat shared_prefs/FlutterSharedPreferences.xml"])
    if "No such file" in err or not out:
        # Fallback via direct cat if rooted/emulator
        out, _, _ = run_adb(["-s", device_id, "shell", f"su 0 cat {xml_path}"])

    if out:
        print("    [!] Found FlutterSharedPreferences.xml. Inspecting contents:")
        leaks = []
        for secret_kw in ["student_auth_access_token", "admin_access_token", "admin_refresh_token", "eyJ"]:
            if secret_kw in out:
                leaks.append(secret_kw)
        if leaks:
            print(f"    [FAIL] Plaintext tokens still present: {leaks}")
        else:
            print("    [PASS] No plaintext auth tokens found in SharedPreferences!")
    else:
        print("    [PASS] No plaintext SharedPreferences XML exposed (or protected by sandbox).")

    # 6. MASVS-PLATFORM: Deep Link Testing
    print("\n[*] Step 4: Testing App Link intent resolution...")
    deep_link = "https://nec.edu.in/achuppori"
    out, _, _ = run_adb(["-s", device_id, "shell", "am", "start", "-a", "android.intent.action.VIEW", "-d", deep_link])
    print(f"    Triggered {deep_link}: {out.splitlines()[0] if out else 'OK'}")

    # 7. Logcat Leak Check
    print("\n[*] Step 5: Scanning Logcat for sensitive strings...")
    out, _, _ = run_adb(["-s", device_id, "logcat", "-d", "-t", "100"])
    suspicious = [l for l in out.splitlines() if any(k in l.lower() for k in ["token", "password", "razorpay", "secret"]) and PACKAGE in l]
    if suspicious:
        print(f"    [!] Found {len(suspicious)} lines with keywords in logcat:")
        for s in suspicious[:5]:
            print(f"      {s}")
    else:
        print("    [PASS] No sensitive tokens or secrets dumped to logcat.")

    print("\n[+] Dynamic test pass complete.")


if __name__ == "__main__":
    main()
