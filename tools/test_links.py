import json
from pathlib import Path
import unittest
from unittest.mock import patch

from tools import check_links as links


class CommitLinks(unittest.TestCase):
    def setUp(self):
        result = json.loads((links.ROOT / "docs/acceptance/results.json").read_bytes())
        self.test = "T-E04-4"
        self.row = result[self.test]
        self.report = json.loads((links.ROOT / next(iter(self.row["evidence"]))).read_bytes())
        self.commit = self.report["commit"]
        self.task = Path(self.report["artifact"]).stem
        self.parent = links.git("rev-parse",self.commit+"^").decode().strip()
        self.trailer = self.report["artifactSHA256"]
        self.history = {self.task: (self.commit,self.parent,self.trailer)}

    def test_original_and_corruption(self):
        self.assertEqual(links.verify_case(self.test,self.row,self.history), self.commit)
        for index in (0,1,2):
            fields = list(self.history[self.task])
            fields[index] = "0"*len(fields[index])
            with self.subTest(index=index), self.assertRaisesRegex(ValueError,"mismatch"):
                links.verify_case(self.test,self.row,{self.task:tuple(fields)})

    def test_substituted_source(self):
        for key in ("runner","code"):
            row = dict(self.row)
            row[key] = {next(iter(row[key])):"0"*64}
            with self.assertRaisesRegex(ValueError, key+" mismatch"):
                links.verify_case(self.test,row,self.history)

    def test_wrong_receipt_and_tree(self):
        with self.assertRaisesRegex(ValueError,"receipt changes"):
            links.tree_without_receipt(self.commit,self.parent,"evidence/OTHER.json")
        with patch.object(links,"reconstruct",return_value="wrong"), self.assertRaisesRegex(ValueError,"tree mismatch"):
            links.verify_case(self.test,self.row,self.history)

    def test_unplanned(self):
        def original_without_id(raw):
            doc=json.loads(raw)
            if "tests" in doc:
                doc["tests"]=[]
            return doc
        with patch.object(links,"parse_json",side_effect=original_without_id), self.assertRaisesRegex(ValueError,"unplanned"):
            links.verify_case(self.test,self.row,self.history)
