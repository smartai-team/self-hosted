"""One-way allowlisted import of shared UI. Inspect diffs before publishing."""
from pathlib import Path
import re,sys
source=Path(sys.argv[1])
target=Path(__file__).parent
pending={}
def write(file,value):
 if file.endswith((".tsx",".js")):value=value.rstrip()+b"\n"
 p=target/file
 if '--check' in sys.argv:
  if p.read_bytes()!=value:raise SystemExit(f'Shared UI differs: {file}')
 else:pending[p]=value
for f in ['lib/designSystem.ts','lib/taskBoardDisplayColumns.ts','lib/mcPortal.tsx','lib/mcCtaClasses.ts']:
 write(f,(source/'src'/f).read_bytes())
write('globals.css',(source/'src/globals.css').read_text().split('\n',1)[1].encode())
write('logo.png',(source/'public/brand/sat-logo-square-sage-glow.png').read_bytes())
write('tailwind.config.js',(source/'tailwind.config.js').read_bytes())
s=(source/'src/components/ui.tsx').read_text()
s=re.sub(r'^import .*modelPickerFormat";\n','',s,flags=re.M)
s=s[:s.index('export function ModelRequestUnitBadge')]+s[s.index('export function Spinner'):s.index('/**\n * Model id picker:')]+s[s.index('export function UiToggleSwitch'):]
write('components/ui.tsx',s.encode())
s=(source/'src/router/App.tsx').read_text()
icons=['Dashboard','Chat','Agents','Build','Factory','Imagine','Workflows','Artifacts','Skills']
def icon(name):
 # The Factory icon moved to its own file. Import only its named SVG component.
 text=(source/'src/components/FactoryNavIcon.tsx').read_text() if name=='Factory' else s
 match=re.search(r'^' + (r'export ' if name=='Factory' else '') + r'(function '+name+r'NavIcon\(\) \{.*?\n\})',text,re.S|re.M)
 if not match:raise SystemExit(f'Unable to locate {name}NavIcon')
 return 'export '+match[1]
a='\n'.join(map(icon,icons))
a+='\nexport function sidebar(desktopSidebarExpanded:boolean,isDarkTheme:boolean,sidebarNavBounceKey:string) {\n'+s[s.index('  const desktopNavClassName ='):s.index('  const mobileNavClassName =')]+'  return desktopNavClassName;\n}\n'
write('components/navigation.tsx',a.encode())
write('components/TasksIcon.tsx',(source/'src/components/TasksIcon.tsx').read_bytes())
s=(source/'src/views/imagine/ImagineCreateTitle.tsx').read_text()
write('components/ImagineCreateTitle.tsx',('type ImagineCreationMode = "image" | "video" | "faceless";\n'+s.split('\n',1)[1]).encode())
s=(source/'src/views/factory/factory.css').read_text()
write('factory.css',s[s.index('.sf-runtime-flow { padding:'):s.index('.sf-flow-loop { display:')].encode())

# Finish all extractions before replacing any snapshot.
for path,value in pending.items():path.write_bytes(value)
