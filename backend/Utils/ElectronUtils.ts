import { app, net, protocol } from 'electron'
import path from 'path'
import { pathToFileURL } from 'url'

// The packaged frontend is served from app://editor instead of file://. Spoke runs in an iframe and accesses its parent
// window directly, which only works if both run in the same process. Newer Electron versions always isolate file:// pages.
const scheme = 'app'
const origin = `${scheme}://editor`
const buildPath = path.join(__dirname, '../..')

// Must be called before the app is ready
protocol.registerSchemesAsPrivileged([
    { scheme, privileges: { standard: true, secure: true, supportFetchAPI: true, stream: true } },
])

export const registerAppProtocol = () => {
    protocol.handle(scheme, (request) => {
        const filePath = path.join(buildPath, decodeURIComponent(new URL(request.url).pathname))
        if(!filePath.startsWith(buildPath + path.sep)) {
            return new Response('Not found', { status: 404 })
        }
        return net.fetch(pathToFileURL(filePath).toString())
    })
}

export const loadPage = (window: Electron.BrowserWindow, page: string) => {
    if(app.isPackaged) {
        window.loadURL(`${origin}/index.html#/${page}`)
    } else {
        window.loadURL(`http://localhost:3000#/${page}`)
    }
}
