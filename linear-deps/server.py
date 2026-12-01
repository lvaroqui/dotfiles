#!/usr/bin/env python3
"""Local web app showing the issues of a Linear project and how they depend on each other.

Needs a Linear personal API key (https://linear.app/settings/account/security), read from
the LINEAR_API_KEY environment variable or from ~/.config/linear-deps/api-key.
"""

import argparse
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request
import webbrowser
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

API_URL = "https://api.linear.app/graphql"
INDEX_HTML = Path(__file__).resolve().parent / "index.html"
KEY_FILE = Path(os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config") / "linear-deps" / "api-key"
UUID_RE = re.compile(r"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$", re.IGNORECASE)

api_key = None

ISSUE_FIELDS = """
fragment IssueFields on Issue {
  id identifier title url priority priorityLabel estimate
  state { name type color }
  assignee { name displayName avatarUrl }
  labels(first: 10) { nodes { name color } }
  parent { id }
  project { id name }
  projectMilestone { id name sortOrder targetDate }
  team { key }
  attachments(first: 10, filter: { url: { contains: "/pull/" } }) { nodes { url title metadata } }
}
"""

# GitHub pull request statuses that mean the PR is no longer open.
CLOSED_PR_STATUSES = {"merged", "closed"}

PROJECTS_QUERY = """
query Projects($after: String) {
  projects(first: 100, after: $after) {
    pageInfo { hasNextPage endCursor }
    nodes {
      id name slugId url status { name type color } teams(first: 5) { nodes { key } }
      lead { name displayName isMe }
    }
  }
}
"""

# Projects where the API key's user is a member, or has open issues assigned.
MY_PROJECTS_QUERY = """
query MyProjects($after: String) {
  projects(first: 100, after: $after, filter: { or: [
    { members: { some: { isMe: { eq: true } } } }
    { issues: { some: { assignee: { isMe: { eq: true } }, state: { type: { nin: ["completed", "canceled"] } } } } }
  ] }) {
    pageInfo { hasNextPage endCursor }
    nodes { id }
  }
}
"""

PROJECT_QUERY = """
query Project($id: String!) {
  project(id: $id) { id name slugId url status { name type } }
}
"""

# Linear rejects queries above 10,000 complexity points, and nested connections multiply
# the cost. Keeping issue pages at 50 and relation pages at 20 stays well under the limit;
# the rare issue with more than 20 relations gets follow-up queries.
PROJECT_ISSUES_QUERY = ISSUE_FIELDS + """
query ProjectIssues($id: String!, $after: String) {
  project(id: $id) {
    issues(first: 50, after: $after) {
      pageInfo { hasNextPage endCursor }
      nodes {
        ...IssueFields
        relations(first: 20) {
          pageInfo { hasNextPage endCursor }
          nodes { id type relatedIssue { id } }
        }
        inverseRelations(first: 20) {
          pageInfo { hasNextPage endCursor }
          nodes { id type issue { id } }
        }
      }
    }
  }
}
"""

# Formatted with ("relations", "relatedIssue") or ("inverseRelations", "issue").
MORE_RELATIONS_QUERY = """
query MoreRelations($id: String!, $after: String) {
  issue(id: $id) {
    %s(first: 100, after: $after) {
      pageInfo { hasNextPage endCursor }
      nodes { id type %s { id } }
    }
  }
}
"""

ISSUES_BY_ID_QUERY = ISSUE_FIELDS + """
query IssuesById($ids: [ID!], $after: String) {
  issues(filter: { id: { in: $ids } }, first: 50, after: $after, includeArchived: true) {
    pageInfo { hasNextPage endCursor }
    nodes { ...IssueFields }
  }
}
"""


CREATE_RELATION_MUTATION = """
mutation CreateRelation($input: IssueRelationCreateInput!) {
  issueRelationCreate(input: $input) { success }
}
"""

DELETE_RELATION_MUTATION = """
mutation DeleteRelation($id: String!) {
  issueRelationDelete(id: $id) { success }
}
"""


class LinearError(Exception):
    pass


def gql(query, variables):
    request = urllib.request.Request(
        API_URL,
        data=json.dumps({"query": query, "variables": variables}).encode(),
        headers={"Content-Type": "application/json", "Authorization": api_key, "User-Agent": "linear-deps"},
    )
    try:
        with urllib.request.urlopen(request, timeout=30) as response:
            payload = json.load(response)
    except urllib.error.HTTPError as error:
        try:
            payload = json.load(error)
        except ValueError:
            raise LinearError(f"Linear API returned HTTP {error.code}") from None
    except urllib.error.URLError as error:
        raise LinearError(f"Could not reach Linear: {error.reason}") from None
    except TimeoutError:
        raise LinearError("Linear API timed out") from None
    if payload.get("errors"):
        raise LinearError("; ".join(e.get("message", "unknown error") for e in payload["errors"]))
    return payload["data"]


def paginate(query, variables, *path):
    """Yield every node of the connection found at `path` in the query's result."""
    variables = dict(variables)
    while True:
        connection = gql(query, variables)
        for key in path:
            connection = connection[key]
        yield from connection["nodes"]
        if not connection["pageInfo"]["hasNextPage"]:
            return
        variables["after"] = connection["pageInfo"]["endCursor"]


def project_key(ref):
    """Turn a project ID, slug ID or URL (https://linear.app/<org>/project/<name>-<slugId>/...) into an ID Linear accepts."""
    ref = ref.strip()
    if UUID_RE.match(ref):
        return ref
    match = re.search(r"/project/([^/?#]+)", ref)
    if match:
        ref = match.group(1)
    return ref.rsplit("-", 1)[-1]


def list_projects():
    """Lists all projects. Marks with "mine" the ones the user leads, is a member of, or has open issues in."""
    projects = list(paginate(PROJECTS_QUERY, {}, "projects"))
    mine = {project["id"] for project in paginate(MY_PROJECTS_QUERY, {}, "projects")}
    for project in projects:
        project["teams"] = [team["key"] for team in project["teams"]["nodes"]]
        lead = project.pop("lead")
        project["lead"] = (lead["displayName"] or lead["name"]) if lead else None
        project["mine"] = project["id"] in mine or bool(lead and lead["isMe"])
    return projects


def all_relations(issue, field, other_end):
    connection = issue[field]
    yield from connection["nodes"]
    if connection["pageInfo"]["hasNextPage"]:
        variables = {"id": issue["id"], "after": connection["pageInfo"]["endCursor"]}
        yield from paginate(MORE_RELATIONS_QUERY % (field, other_end), variables, "issue", field)


def open_pull_requests(node):
    """Lists the open pull requests that Linear's GitHub integration attached to the issue."""
    pull_requests = []
    for attachment in node["attachments"]["nodes"]:
        metadata = attachment["metadata"] or {}
        if metadata.get("number") is None or metadata.get("status") in CLOSED_PR_STATUSES:
            continue
        pull_requests.append({
            "url": attachment["url"],
            "title": attachment["title"],
            "number": metadata["number"],
            "repo": metadata.get("repoName"),
            "status": metadata.get("status"),
        })
    return sorted(pull_requests, key=lambda pr: (pr["repo"] or "", pr["number"]))


def issue_json(node, external):
    return {
        "id": node["id"],
        "identifier": node["identifier"],
        "title": node["title"],
        "url": node["url"],
        "priority": node["priority"],
        "priorityLabel": node["priorityLabel"],
        "estimate": node["estimate"],
        "state": node["state"],
        "assignee": node["assignee"],
        "labels": node["labels"]["nodes"],
        "parentId": (node["parent"] or {}).get("id"),
        "projectName": (node["project"] or {}).get("name"),
        "milestone": node["projectMilestone"],
        "team": node["team"]["key"],
        "pullRequests": open_pull_requests(node),
        "external": external,
    }


def fetch_project(ref):
    """Fetch a project's issues, their relations, and the issues outside the project they point to."""
    project = gql(PROJECT_QUERY, {"id": project_key(ref)})["project"]
    issues, relations = {}, {}

    def add_relation(relation, source, target):
        # "similar" relations are Linear's automatic suggestions, not something people linked.
        if relation["type"] != "similar":
            relations[relation["id"]] = {"id": relation["id"], "type": relation["type"], "from": source, "to": target}

    for node in paginate(PROJECT_ISSUES_QUERY, {"id": project["id"]}, "project", "issues"):
        for relation in all_relations(node, "relations", "relatedIssue"):
            add_relation(relation, node["id"], relation["relatedIssue"]["id"])
        for relation in all_relations(node, "inverseRelations", "issue"):
            add_relation(relation, relation["issue"]["id"], node["id"])
        issues[node["id"]] = issue_json(node, external=False)

    referenced = {r["from"] for r in relations.values()} | {r["to"] for r in relations.values()}
    referenced |= {issue["parentId"] for issue in issues.values() if issue["parentId"]}
    outside = sorted(referenced - issues.keys())
    for start in range(0, len(outside), 50):
        for node in paginate(ISSUES_BY_ID_QUERY, {"ids": outside[start : start + 50]}, "issues"):
            issues[node["id"]] = issue_json(node, external=True)

    return {"project": project, "issues": list(issues.values()), "relations": list(relations.values())}


def apply_changes(changes):
    """Create "blocks" relations and delete relations; report each failure instead of stopping."""
    errors = []
    for link in changes.get("create", []):
        try:
            variables = {"input": {"issueId": link["from"], "relatedIssueId": link["to"], "type": "blocks"}}
            gql(CREATE_RELATION_MUTATION, variables)
        except LinearError as error:
            errors.append({"op": "create", "from": link["from"], "to": link["to"], "message": str(error)})
    for relation_id in changes.get("delete", []):
        try:
            gql(DELETE_RELATION_MUTATION, {"id": relation_id})
        except LinearError as error:
            errors.append({"op": "delete", "id": relation_id, "message": str(error)})
    return {"errors": errors}


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        # The server holds an API key, so only answer requests addressed to it by name
        # (guards against DNS rebinding from other sites open in the browser).
        if self.headers.get("Host") not in self.server.allowed_hosts:
            self.send_error(403)
            return
        url = urllib.parse.urlsplit(self.path)
        try:
            if url.path == "/":
                self.reply(200, INDEX_HTML.read_bytes(), "text/html; charset=utf-8")
            elif url.path == "/api/projects":
                self.reply_json(200, list_projects())
            elif url.path == "/api/project":
                ref = urllib.parse.parse_qs(url.query).get("ref", [""])[0]
                self.reply_json(200, fetch_project(ref))
            else:
                self.send_error(404)
        except LinearError as error:
            print(f"Linear API error: {error}", file=sys.stderr)
            self.reply_json(502, {"error": str(error)})

    def do_POST(self):
        # Writes must come from the app's own page: other sites can't send a JSON body
        # to this origin without a CORS preflight, which this server never approves.
        origin_ok = self.headers.get("Origin") in {f"http://{host}" for host in self.server.allowed_hosts}
        json_ok = self.headers.get("Content-Type", "").startswith("application/json")
        if self.headers.get("Host") not in self.server.allowed_hosts or not origin_ok or not json_ok:
            self.send_error(403)
            return
        if urllib.parse.urlsplit(self.path).path != "/api/relations":
            self.send_error(404)
            return
        try:
            changes = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))))
            self.reply_json(200, apply_changes(changes))
        except (ValueError, KeyError, TypeError, AttributeError):
            self.reply_json(400, {"error": "Malformed request"})

    def reply_json(self, status, data):
        self.reply(status, json.dumps(data).encode(), "application/json")

    def reply(self, status, body, content_type):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, format, *args):
        pass


def load_api_key():
    key = os.environ.get("LINEAR_API_KEY", "").strip()
    if not key and KEY_FILE.is_file():
        key = KEY_FILE.read_text().strip()
    if not key:
        sys.exit(
            "No Linear API key found. Create a personal API key at "
            "https://linear.app/settings/account/security, then either export "
            f"LINEAR_API_KEY or save it to {KEY_FILE}"
        )
    return key


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--port", type=int, default=7878, help="port to listen on (default: 7878)")
    parser.add_argument("--no-browser", action="store_true", help="don't open the app in a browser")
    parser.add_argument(
        "--allow-host",
        action="append",
        default=[],
        metavar="HOST",
        help="also answer requests for HOST, e.g. 'localhost' behind a reverse proxy (repeatable)",
    )
    args = parser.parse_args()

    global api_key
    api_key = load_api_key()
    try:
        server = ThreadingHTTPServer(("127.0.0.1", args.port), Handler)
    except OSError as error:
        sys.exit(f"Cannot listen on port {args.port}: {error.strerror}. Pick another one with --port.")
    port = server.server_address[1]
    server.allowed_hosts = {f"127.0.0.1:{port}", f"localhost:{port}", *args.allow_host}

    url = f"http://127.0.0.1:{port}/"
    print(f"Serving on {url} (Ctrl+C to stop)")
    if not args.no_browser:
        webbrowser.open(url)
    try:
        server.serve_forever()
    except KeyboardInterrupt:
        pass


if __name__ == "__main__":
    main()
