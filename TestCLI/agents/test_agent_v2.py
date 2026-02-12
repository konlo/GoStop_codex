#!/usr/bin/env python3
import argparse
import json
import os
import socket
import sys
import time
from datetime import datetime


class GoStopAgentV2:
    def __init__(self, host="127.0.0.1", port=8080):
        self.host = host
        self.port = port
        self.sock = None
        self.buffer = b""
        self.log_file = "game_log.txt"
        self.anomaly_file = "anomaly_report.md"
        self.checklist_file = "rule_checklist_report.md"
        self.reset_files()
        self.reset_checks()

    def reset_files(self):
        for path in [self.log_file, self.anomaly_file, self.checklist_file]:
            if os.path.exists(path):
                os.remove(path)

    def reset_checks(self):
        self.checks = {
            "state_polling_available": False,
            "action_guard": True,
            "decision_reachability": False,
            "runtime_error_free": True,
        }

    def log(self, message):
        line = f"[{datetime.now().strftime('%H:%M:%S')}] {message}"
        print(line)
        with open(self.log_file, "a", encoding="utf-8") as f:
            f.write(line + "\n")

    def connect(self):
        self.sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        self.sock.connect((self.host, self.port))
        self.sock.settimeout(2.0)
        self.buffer = b""
        self.log(f"Connected to {self.host}:{self.port}")

    def close(self):
        if self.sock:
            try:
                self.sock.close()
            except OSError:
                pass
            self.sock = None

    def send(self, action, **kwargs):
        payload = {"action": action, "requestId": f"agent-{int(time.time()*1000)}"}
        payload.update(kwargs)
        data = (json.dumps(payload) + "\n").encode("utf-8")
        self.sock.sendall(data)

    def recv(self):
        deadline = time.time() + 2.0
        decoder = json.JSONDecoder()
        while time.time() < deadline:
            if self.buffer.strip():
                try:
                    text = self.buffer.decode("utf-8")
                    stripped = text.lstrip()
                    lead = len(text) - len(stripped)
                    obj, idx = decoder.raw_decode(stripped)
                    self.buffer = text[lead + idx :].encode("utf-8")
                    return obj
                except (UnicodeDecodeError, json.JSONDecodeError):
                    pass
            chunk = self.sock.recv(65536)
            if not chunk:
                return None
            self.buffer += chunk
        return None

    def request(self, action, **kwargs):
        self.send(action, **kwargs)
        resp = self.recv()
        if resp is None:
            self.fail("Communication Error", f"No response for action={action}")
            return None
        if resp.get("status") == "error":
            self.checks["action_guard"] = self.checks["action_guard"] and resp.get("errorCode") != "internalError"
        return resp

    def recover_state(self, state):
        phase = state.get("gamePhase")
        if state.get("isReplayMode") is True:
            self.request("quit")
            state = self.request("state").get("state")
        if state.get("isPaused") is True:
            self.request("resume")
            state = self.request("state").get("state")
        if phase in ("setup", "gameOver"):
            self.request("start")
            state = self.request("state").get("state")
        return state

    def play_round(self, round_idx):
        self.log(f"--- Round {round_idx} start ---")
        state_resp = self.request("state")
        if not state_resp or "state" not in state_resp:
            return False

        self.checks["state_polling_available"] = True
        state = state_resp["state"]
        state = self.recover_state(state)

        stuck_step = None
        stuck_since = time.time()

        while True:
            time.sleep(0.25)
            resp = self.request("state")
            if not resp or "state" not in resp:
                return False
            state = resp["state"]

            phase = state.get("gamePhase")
            step = state.get("turnStep")
            current = state.get("currentPlayerIndex")

            if phase == "gameOver":
                self.log(f"Round {round_idx} ended")
                return True

            if state.get("isPaused") or state.get("isReplayMode") or phase in ("setup",):
                state = self.recover_state(state)
                continue

            if step == "decision":
                self.checks["decision_reachability"] = True

            if current != 0:
                stuck_step = None
                continue

            if step != stuck_step:
                stuck_step = step
                stuck_since = time.time()
            elif time.time() - stuck_since > 12.0:
                self.fail("Stuck State", f"step={step} did not change for 12s")
                return False

            players = state.get("players", [])
            hand = players[0].get("handCards", []) if players else []
            table = state.get("tableCards", [])
            pending = state.get("pendingMatchCard")

            if step == "selectHandCard":
                if not hand:
                    self.fail("Logic Error", "selectHandCard but hand is empty")
                    return False
                card = hand[0]
                self.request("play", cardId=card.get("id"))

            elif step in ("matchHandCard", "matchDrawnCard"):
                if pending is None:
                    self.fail("Logic Error", f"{step} but pendingMatchCard is null")
                    return False
                month = pending.get("month")
                matches = [c for c in table if c.get("month") == month]
                if not matches:
                    self.fail("Logic Error", f"{step} but no matching table card for month={month}")
                    return False
                self.request("select", tableCardId=matches[0].get("id"))

            elif step == "decision":
                # finish quickly for test pass/fail determinism
                self.request("stop")

    def fail(self, issue, context):
        self.checks["runtime_error_free"] = False
        report = [
            "# GoStop AI Anomaly Report",
            f"Generated at: {datetime.now().strftime('%Y-%m-%d %H:%M:%S')}",
            "",
            "## Issue",
            issue,
            "",
            "## Context",
            context,
            "",
            "## Checks",
        ]
        for key, value in self.checks.items():
            report.append(f"- {key}: {'PASS' if value else 'FAIL'}")

        with open(self.anomaly_file, "w", encoding="utf-8") as f:
            f.write("\n".join(report) + "\n")
        self.log(f"Anomaly report generated: {self.anomaly_file}")

    def write_checklist(self, rounds, reason):
        lines = [
            "# GoStop Rule Checklist Report",
            f"Generated at: {datetime.now().strftime('%Y-%m-%d %H:%M:%S')}",
            f"Rounds: {rounds}",
            f"Reason: {reason}",
            "",
            "| Check ID | Required | Status |",
            "| --- | --- | --- |",
        ]
        for key in sorted(self.checks.keys()):
            status = "PASS" if self.checks[key] else "FAIL"
            lines.append(f"| {key} | Yes | {status} |")
        lines.append("")
        lines.append("Overall required checks: " + ("PASS" if all(self.checks.values()) else "FAIL"))

        with open(self.checklist_file, "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")

        self.log(f"Checklist updated: {self.checklist_file}")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--host", default="127.0.0.1")
    parser.add_argument("--port", default=8080, type=int)
    parser.add_argument("--rounds", default=100, type=int)
    args = parser.parse_args()

    agent = GoStopAgentV2(host=args.host, port=args.port)
    try:
        agent.connect()
        ok = True
        for i in range(1, args.rounds + 1):
            if not agent.play_round(i):
                ok = False
                break
        agent.write_checklist(args.rounds, "completed" if ok else "failed")
        if not ok:
            sys.exit(1)
    finally:
        agent.close()


if __name__ == "__main__":
    main()
