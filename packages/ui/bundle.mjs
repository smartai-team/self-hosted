import {build} from 'esbuild'
import postcss from 'postcss'
import tailwind from 'tailwindcss'
import config from './tailwind.config.js'
import {readFile,writeFile,mkdir,copyFile} from 'node:fs/promises'
const out='dist/web'
await mkdir(out,{recursive:true})
for(const font of ["Inter","PlusJakartaSans","PlayfairDisplay"]){
 await copyFile("clients/apple/Smart AI Teams/Fonts/"+font+"-Variable.ttf",out+"/"+font+".ttf")
}
await copyFile('packages/ui/logo.png',out+'/logo.png')
await build({entryPoints:['packages/ui/workspace.tsx'],outfile:out+'/workspace.js',minify:true,bundle:true,jsx:'automatic',define:{'process.env.NODE_ENV':'"production"'}})
const css = (await Promise.all(['globals','factory','workspace'].map(name=>readFile('packages/ui/'+name+'.css','utf8')))).join('\n')
const result=await postcss([tailwind({...config,content:['./packages/ui/**/*.{ts,tsx}']})]).process(css,{from:undefined})
await writeFile(out+'/workspace.css',result.css)
