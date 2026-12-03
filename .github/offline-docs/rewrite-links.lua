-- Pandoc Lua filter used by .github/scripts/build-offline-docs.sh.
-- Rewrites the wiki-style internal links (Page, ./Page, Page#anchor) to the
-- generated HTML files (Page.html). The Home page becomes index.html.
-- A link to a wiki page that does not exist stops the build.

local wiki_dir = os.getenv("WIKI_DIR") or "wiki"

local function file_exists(path)
  local f = io.open(path, "r")
  if f then f:close() return true end
  return false
end

function Link(el)
  local target = el.target

  -- In-page anchors and anything with a URI scheme (https:, mailto:) are left untouched.
  if target:sub(1, 1) == "#" or target:match("^[%a][%w+.-]*:") then
    return nil
  end

  local page, anchor = target:match("^([^#]*)(#?.*)$")
  page = page:gsub("^%./", ""):gsub("%.md$", "")

  if page == "" or page:find("/", 1, true) then
    io.stderr:write("offline-docs: unsupported link target '" .. target .. "'\n")
    error("unsupported link target: " .. target)
  end

  if not file_exists(wiki_dir .. "/" .. page .. ".md") then
    io.stderr:write("offline-docs: link to unknown wiki page '" .. target .. "'\n")
    error("link to unknown wiki page: " .. target)
  end

  if page == "Home" then page = "index" end
  el.target = page .. ".html" .. anchor
  return el
end
