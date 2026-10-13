"""Desktop's message-card question identity, pending state, and native reply."""
import json
import time

OPEN = "<send_user_message_question_reply>"
CLOSE = "</send_user_message_question_reply>"
METHOD = "char/desktopAsyncQuestions"  # Internal normalized discriminator, never sent on the wire.


def reply_entries(item):
    if item.get("type") == "steeringUserMessage" and item.get("status") != "accepted": return []
    content = item.get("content") if item.get("type") == "userMessage" else item.get("input") if item.get("type") == "steeringUserMessage" else None
    if not isinstance(content, list) or len(content) != 1 or (content[0] if isinstance(content[0], dict) else {}).get("type") != "text": return []
    text = (content[0].get("text") or "").strip()
    if not text.startswith(OPEN) or not text.endswith(CLOSE): return []
    try:
        entries = json.loads(text[len(OPEN):-len(CLOSE)])
        if isinstance(entries, dict): entries = [entries]
        if not isinstance(entries, list) or not entries or any(
                not isinstance(entry, dict) or any(not isinstance(entry.get(key), str)
                for key in ["questionItemId", "question", "answer"]) for entry in entries): return []
        return entries
    except ValueError: return []


def turns(state):
    history = (state.get("turnHistory") or {}).get("history") or {}
    return (history.get("entitiesByKey") or {}).values()


def pending(state):
    # Only an unambiguous active native turn is actionable. Completed history
    # remains projected for receipts, but cannot resurrect old questions.
    active = [turn for turn in turns(state) if turn.get("status") == "inProgress" and turn.get("turnId")]
    if len(active) != 1: return []
    turn = active[0]; items = turn.get("items", {})
    items = items.values() if isinstance(items, dict) else items
    items = list(items)
    answered = {entry["questionItemId"] for item in items for entry in reply_entries(item)}
    questions = []
    for item in items:
        if item.get("type") != "agentMessage" or not isinstance(item.get("id"), str): continue
        for index, question in enumerate(item.get("questions") or []):
            identity = json.dumps(["request_user_input_async", item["id"], index], separators=(",", ":"), ensure_ascii=False)
            if identity in answered: continue
            if not isinstance(question, dict) or not isinstance(question.get("title"), str): continue
            options = question.get("options") or []
            if not isinstance(options, list): continue
            if any(not isinstance(option, str) for option in options): continue
            questions.append({"id": identity, "header": "", "question": question["title"], "isOther": True,
                              "isSecret": False, "options": [{"label": option, "description": ""} for option in options]})
    if not questions: return []
    return [{"id": "async:"+turn["turnId"], "method": METHOD,
             "params": {"threadId": state["id"], "turnId": turn["turnId"], "itemId": turn["turnId"], "questions": questions}}]


def submission(record, expected, client_id, state):
    entries = [{"questionItemId": question["id"], "question": question["question"], "answer": expected[question["id"]][0]}
               for question in record["native"]["params"]["questions"]]
    text = OPEN+"\n"+json.dumps(entries, ensure_ascii=False, separators=(",", ":"))+"\n"+CLOSE
    context = {"prompt": text, "turnTrigger": "send_user_message_async_question", "addedFiles": [], "fileAttachments": [],
               "ideContext": None, "imageAttachments": [], "workspaceRoots": [state.get("cwd") or "/"]}
    restore = {"id": client_id, "text": text, "context": context, "cwd": state.get("cwd"),
               "createdAt": int(time.time()*1000), "responsesapiClientMetadata": {"source": "codex"}}
    return {"conversationId": state["id"], "input": [{"type": "text", "text": text, "text_elements": []}],
            "restoreMessage": restore, "clientUserMessageId": client_id, "attachments": []}


def receipt_matches(state, native, expected, client_id):
    for turn in turns(state):
        if turn.get("turnId") != native["params"]["turnId"]: continue
        items = turn.get("items", {})
        for item in items.values() if isinstance(items, dict) else items:
            if item.get("clientUserMessageId") != client_id: continue
            entries = reply_entries(item)
            wanted = {q["id"]: {"questionItemId": q["id"], "question": q["question"], "answer": expected[q["id"]][0]}
                      for q in native["params"]["questions"]}
            actual = {entry["questionItemId"]: entry for entry in entries}
            if len(entries) == len(wanted) and actual == wanted: return True
    return False
