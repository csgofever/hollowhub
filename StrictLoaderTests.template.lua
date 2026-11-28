local prefix=[======[
-- STRICT_PREFIX
]======]
local results={}
local function test(name,fetch,expected)
    local calls,files=0,0
    local env=setmetatable({game={HttpGet=function()calls+=1;return fetch()end},
        getgenv=function()return {PBLoader={LocalLibrary={Version=3,CreateWindow=function()end}}}end,
        readfile=function()files+=1;error('No files')end},{__index=getfenv(0)})
    local chunk=assert(loadstring(prefix..'\nreturn Library','StrictLoaderTest'));setfenv(chunk,env)
    local ok,value=pcall(chunk)
    local passed=ok==expected and calls==1 and files==0
    table.insert(results,{Name=name,Passed=passed,Error=not passed and tostring(value) or nil})
end
test('remote accepted',function()return 'return {Version=3,CreateWindow=function()end}'end,true)
test('HTTP failure does not fall back',function()error('HTTP unavailable')end,false)
test('empty response does not fall back',function()return ''end,false)
test('nil response does not fall back',function()return nil end,false)
test('old library rejected',function()return 'return {Version=2,CreateWindow=function()end}'end,false)
test('syntax error does not fall back',function()return 'local ='end,false)
local passed=0;for _,r in ipairs(results)do if r.Passed then passed+=1 end end
getgenv().HollowStrictLoaderTests={Passed=passed,Total=#results,Results=results}
