import { test } from "node:test";
import assert from "node:assert/strict";
import { applyExactEdits, readLines, searchLines } from "./projectEdits.js";

test("bounded inclusive reads preserve indentation and CRLF", () => {
  assert.deepEqual(readLines("a\r\n  b\r\nc\nd", 2, 3), {
    text: "  b\r\nc", startLine: 2, endLine: 3, totalLines: 4, nextLine: 4, truncated: false,
  });
  assert.equal(readLines("x\n".repeat(240),1,500).nextLine,201);
  assert.equal(readLines("x".repeat(9000),1,1).truncated,true);
  assert.throws(() => readLines("a",2,3),/INVALID_LINE_RANGE/);
});
test("search is literal with one result per line and an exact continuation", () => {
  const text = "a\na.b a.b\naxb\n.a.b";
  assert.deepEqual(searchLines(text, "a.b", 1, 1), {
    matches: [{line:2,column:1,excerpt:"a.b a.b"}], nextLine:4,
  });
  assert.equal(searchLines(text,"a.b",4).matches[0].column,2);
  assert.throws(() => searchLines(text,"\n"), /INVALID_SEARCH/);
});
test("edits are independent, literal, and unambiguous", () => {
  const edit = (before:string, after = "") => ({before,after});
  assert.equal(applyExactEdits("first second", [edit("second","$&"),edit("first","second")]),"second $&");
  assert.throws(() => applyExactEdits("aaa",[edit("aa")]), /EDIT_AMBIGUOUS/);
  assert.throws(() => applyExactEdits("abc",[edit("ab"),edit("bc")]), /OVERLAPPING_EDITS/);
  assert.throws(() => applyExactEdits("abc",[edit("d")]), /EDIT_NOT_FOUND/);
  assert.throws(() => applyExactEdits("abc",[edit("")]), /EMPTY_EDIT/);
});
