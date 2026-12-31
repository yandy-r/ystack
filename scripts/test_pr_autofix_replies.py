"""Exercise the documented review reply commands without contacting GitHub."""

import json
import os
import re
import subprocess
import tempfile
import unittest
from pathlib import Path

SKILL = Path(__file__).resolve().parents[1] / "ycc/skills/pr-autofix"


class ReplyTests(unittest.TestCase):
    def test_fixer_inputs_keep_comment_ids(self) -> None:
        shapes = (SKILL / "references/data-shapes.md").read_text()
        self.assertRegex(shapes, r"Comment ID: +<comment_id>")
        for index in (1, 2):
            self.assertIn(f"CommentID=<comment_id_{index}>", shapes)

    def test_review_replies(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            git = Path(tmp) / "git"
            git.write_text(
                '#!/bin/sh\n[ "$*" = "remote get-url origin" ] || exit 1\necho https://github.com/fixture/fixture.git\n'
            )
            git.chmod(0o755)
            gh = Path(tmp) / "gh"
            gh.write_text("""#!/bin/sh
case "$1 $2" in
  'auth status'|'pr view') exit 0 ;;
  'repo view') echo fixture ;;
  'api graphql') cat fixture.json ;;
  'api -X') printf '%s\\n' "$@" > request ;;
  *) exit 1 ;;
esac
""")
            gh.chmod(0o755)
            thread = {
                "id": "PRRT_thread",
                "comments": {
                    "nodes": [
                        {"id": "PRRC_root", "databaseId": 123, "author": {"login": "alice"}},
                        {"id": "PRRC_reply", "databaseId": 456},
                    ]
                },
            }
            pr = {"reviewThreads": {"nodes": [thread]}, "comments": {"nodes": []}}
            Path(tmp, "fixture.json").write_text(json.dumps({"data": {"repository": {"pullRequest": pr}}}))

            def run(script: str, *args: str) -> None:
                subprocess.run(
                    [SKILL / "scripts" / script, *args],
                    cwd=tmp,
                    env={"PATH": tmp + os.pathsep + os.pathsep.join(os.get_exec_path())},
                    check=True,
                )

            run("fetch-pr-comments.sh", "--pr", "42", "--out", "records")
            record = json.loads(Path(tmp, "records").read_text())
            self.assertEqual(record["comment_id"], 123)
            commands = re.findall(r"`resolve-thread.sh reply (.*?)`", (SKILL / "SKILL.md").read_text())
            self.assertCountEqual(
                commands,
                [
                    '<pr_number> <root_comment_id> "<failure summary>"',
                    '<pr_number> <root_comment_id> "<reason>"',
                ],
            )
            for body in ("failure summary", "skip reason"):
                run("resolve-thread.sh", "reply", "42", str(record["comment_id"]), body)
                self.assertEqual(
                    Path(tmp, "request").read_text().splitlines(),
                    ["api", "-X", "POST", "/repos/fixture/fixture/pulls/42/comments/123/replies", "-f", f"body={body}"],
                )


if __name__ == "__main__":
    unittest.main()
