-- Gregorian month-grid logic, ported from the shipped calendar main.qml.
local M={}
M.Months={'January','February','March','April','May','June','July','August','September','October','November','December'}
function M.DaysInMonth(y,m)
  if m==2 then return (y%4==0 and (y%100~=0 or y%400==0)) and 29 or 28 end
  return ({31,28,31,30,31,30,31,31,30,31,30,31})[m]
end
function M.Weekday(y,m,d)
  local t={0,3,2,5,0,3,5,1,4,6,2,4}
  if m<3 then y=y-1 end
  return (y+math.floor(y/4)-math.floor(y/100)+math.floor(y/400)+t[m]+d)%7
end
function M.BuildMonth(y,m,first)
  local offset=(M.Weekday(y,m,1)-first)%7
  local out={}
  for i=1,42 do local d=i-1-offset+1;out[i]=(d>=1 and d<=M.DaysInMonth(y,m)) and d or 0 end
  return out
end
function M.Shift(y,m,n)
  local total=y*12+(m-1)+n
  return math.floor(total/12),total%12+1
end
function M.Test()
  assert(M.DaysInMonth(2000,2)==29 and M.DaysInMonth(1900,2)==28)
  assert(M.DaysInMonth(2024,2)==29 and M.DaysInMonth(2026,2)==28)
  assert(M.BuildMonth(2026,10,0)[5]==1 and M.BuildMonth(2026,10,1)[4]==1)
  local a=M.BuildMonth(2026,2,0);assert(a[1]==1 and a[28]==28 and a[29]==0)
  local b=M.BuildMonth(2020,8,0);assert(b[38]==nil or b[38]==0);assert(b[37]==31)
  local y,m=M.Shift(2026,1,-1);assert(y==2025 and m==12)
  y,m=M.Shift(2026,12,1);assert(y==2027 and m==1)
  return 'PASS: Gregorian leap years, Sunday/Monday offsets, empty cells, six-row months and year boundaries'
end
return M
