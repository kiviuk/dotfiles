import unittest
import urllib.parse
from unittest import mock

import fetch_lib
import helium_session_lib
import search_lib


class SearchLibTests(unittest.TestCase):
    def test_parse_results_decodes_uddg_links_and_filters_suspended_rows(self):
        dump = """1. [1]Xiaomi POCO F9 Ultra ab 734,40 € - idealo
   Bereits ab 734,40 € | Xiaomi POCO F9 Ultra

2. [2]Suspended account - X
   account has been suspended

References
1. https://duckduckgo.com/l/?uddg=https%3A%2F%2Fwww.idealo.de%2Fpreisvergleich%2Fpoco-f9-ultra.html
2. https://duckduckgo.com/l/?uddg=https%3A%2F%2Fx.com%2Fsuspended
"""
        results = search_lib.parse_results(dump, 5)
        self.assertEqual(len(results), 1)
        self.assertEqual(results[0]["title"], "Xiaomi POCO F9 Ultra ab 734,40 € - idealo")
        self.assertEqual(
            results[0]["link"],
            "https://www.idealo.de/preisvergleich/poco-f9-ultra.html",
        )
        self.assertIn("734,40", results[0]["snippet"])

    def test_detects_duckduckgo_challenge_markers(self):
        html = "<form id='challenge-form'><div class='anomaly-modal'></div></form>"
        self.assertEqual(fetch_lib.find_challenge_marker(html), "challenge-form")
        self.assertEqual(fetch_lib.find_challenge_marker("<html>ok</html>"), "")

    def test_search_ddg_submits_the_lite_form_with_region(self):
        with mock.patch.object(
            fetch_lib,
            "submit_form_with_helium",
            return_value="<html>no results</html>",
        ) as submit:
            search_lib.search_ddg("OpenAI news", "web", 5)
        submit.assert_called_once_with(
            "https://lite.duckduckgo.com/lite/",
            "q",
            "OpenAI news",
            clean=False,
            timeout=120,
            extra_fields={"kl": "wt-wt"},
            keep_open=False,
        )

    def test_search_ddg_sets_germany_region(self):
        with mock.patch.object(
            fetch_lib,
            "submit_form_with_helium",
            return_value="<html>no results</html>",
        ) as submit:
            search_lib.search(
                "HP OmniBook X 16",
                "web",
                4,
                search_engine="duck",
                region="de",
            )
        self.assertEqual(submit.call_args.kwargs["extra_fields"], {"kl": "de-de"})

    def test_search_google_builds_scoped_url_and_normalizes_rows(self):
        page = {
            "pageUrl": "https://www.google.com/search?q=test",
            "bodyText": "Results",
            "htmlStart": "<html>ok</html>",
            "rows": [
                {
                    "title": "HP OmniBook X 16 - Amazon.de",
                    "url": "https://www.google.com/url?q=https%3A%2F%2Fwww.amazon.de%2Fdp%2FABC",
                    "snippet": "HP OmniBook X 16 bei Amazon",
                },
                {
                    "title": "Duplicate",
                    "url": "https://www.amazon.de/dp/ABC",
                    "snippet": "Duplicate URL",
                },
                {
                    "title": "Suspended account - X",
                    "url": "https://x.com/suspended",
                    "snippet": "account has been suspended",
                },
            ],
        }
        with mock.patch.object(
            fetch_lib, "run_script_with_helium", return_value=page
        ) as run:
            rows = search_lib.search_google(
                "HP OmniBook X 16 amazon", "web", 8, region="de"
            )
        self.assertEqual(len(rows), 1)
        self.assertEqual(rows[0]["url"], "https://www.amazon.de/dp/ABC")
        self.assertIn("HP OmniBook X 16", rows[0]["meta"])
        called_url = run.call_args.args[0]
        params = urllib.parse.parse_qs(urllib.parse.urlparse(called_url).query)
        self.assertEqual(params["q"], ["HP OmniBook X 16 amazon"])
        self.assertEqual(params["gl"], ["de"])
        self.assertEqual(params["hl"], ["de"])
        self.assertEqual(params["num"], ["8"])

    def test_search_google_int_uses_english_us_region(self):
        page = {
            "pageUrl": "https://www.google.com/search?q=test",
            "bodyText": "Results",
            "htmlStart": "<html>ok</html>",
            "rows": [],
        }
        with mock.patch.object(
            fetch_lib, "run_script_with_helium", return_value=page
        ) as run:
            self.assertEqual(
                search_lib.search_google("test", "web", 3, region="int"), []
            )
        params = urllib.parse.parse_qs(
            urllib.parse.urlparse(run.call_args.args[0]).query
        )
        self.assertEqual(params["gl"], ["us"])
        self.assertEqual(params["hl"], ["en"])

    def test_search_google_rejects_challenge_page(self):
        page = {
            "pageUrl": "https://www.google.com/sorry/index",
            "bodyText": "Our systems have detected unusual traffic",
            "htmlStart": "<html>blocked</html>",
            "rows": [],
        }
        with mock.patch.object(
            fetch_lib, "run_script_with_helium", return_value=page
        ):
            with self.assertRaisesRegex(RuntimeError, "challenge or block page"):
                search_lib.search_google("test", "web", 3)

    def test_search_google_accepts_results_with_block_words_in_page(self):
        page = {
            "pageUrl": "https://www.google.com/search?q=test",
            "bodyText": "Captcha help and enable JavaScript tips",
            "htmlStart": "<html>normal results</html>",
            "rows": [
                {
                    "title": "Example result",
                    "url": "https://example.com/",
                    "snippet": "Example snippet",
                }
            ],
        }
        with mock.patch.object(
            fetch_lib, "run_script_with_helium", return_value=page
        ):
            rows = search_lib.search_google("test", "web", 3)
        self.assertEqual(rows[0]["url"], "https://example.com/")

    def test_search_dispatches_engine(self):
        with mock.patch.object(
            search_lib, "search_google", return_value=[{"title": "x"}]
        ) as google:
            rows = search_lib.search(
                "test", "video", 2, 60, search_engine="google", region="de"
            )
        self.assertEqual(rows, [{"title": "x"}])
        google.assert_called_once_with(
            "test", "video", 2, 60, "de", keep_open=False
        )

    def test_keep_open_fetch_uses_visible_session_and_keeps_tab(self):
        with mock.patch.object(fetch_lib, "HeliumSession") as session_cls, \
            mock.patch.object(
                fetch_lib, "fetch_with_helium", return_value="<html>ok</html>"
            ) as helium:
            html = fetch_lib.fetch_page_html(
                "https://example.com/",
                backend="helium",
                clean=False,
                keep_open=True,
            )
        self.assertEqual(html, "<html>ok</html>")
        session_cls.assert_called_once_with(keep_open=True)
        helium.assert_called_once_with(
            "https://example.com/", clean=False, port=9223, keep_open=True
        )

    def test_keep_open_session_leaves_started_browser_running(self):
        session = helium_session_lib.HeliumSession(keep_open=True)
        session.started = True
        with mock.patch.object(session, "_stop_owned") as stop, mock.patch.object(
            session, "_release_lock"
        ):
            session.__exit__(None, None, None)
        stop.assert_not_called()

    def test_search_forwards_keep_open_to_engine(self):
        with mock.patch.object(search_lib, "search_ddg", return_value=[]) as ddg:
            search_lib.search("test", keep_open=True)
        self.assertTrue(ddg.call_args.kwargs["keep_open"])
        with mock.patch.object(
            search_lib, "search_google", return_value=[]
        ) as google:
            search_lib.search("test", search_engine="google", keep_open=True)
        self.assertTrue(google.call_args.kwargs["keep_open"])


if __name__ == "__main__":
    unittest.main()
