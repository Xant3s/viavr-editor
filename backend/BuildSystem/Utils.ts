import AdmZip from 'adm-zip'
import fs from 'fs'
import path from 'path'
import { pipeline } from 'stream/promises'
import yauzl from 'yauzl'

export default class Utils {
    public static async extractZipToPath(zipPath: string, outputPath: string) {
        try {
            await Utils.extractZip(zipPath, outputPath)
        } catch(err) {
            console.log(err)
        }
        return outputPath
    }

    public static async compressToPath(folderPath: string, outputPath: string) {
        const zip = new AdmZip()
        zip.addLocalFolder(folderPath)
        zip.writeZip(outputPath)
    }

    // Extracts entry by entry, so that large projects do not have to fit into memory.
    // yauzl rejects absolute paths and paths containing '..'.
    private static async extractZip(zipPath: string, outputPath: string) {
        await fs.promises.mkdir(outputPath, { recursive: true })
        const zipFile = await yauzl.openPromise(zipPath)
        try {
            for await (const entry of zipFile.eachEntry()) {
                if(Utils.isSymbolicLink(entry)) {
                    throw new Error(`Symbolic links are not supported in zip files: ${entry.fileName}`)
                }
                const entryPath = path.join(outputPath, entry.fileName)
                if(entry.fileName.endsWith('/')) {
                    await fs.promises.mkdir(entryPath, { recursive: true })
                    continue
                }
                await fs.promises.mkdir(path.dirname(entryPath), { recursive: true })
                await pipeline(await zipFile.openReadStreamPromise(entry), fs.createWriteStream(entryPath))
            }
        } finally {
            zipFile.close()
        }
    }

    // The upper 16 bits contain the Unix file mode. Not using fs.constants, which is incomplete on Windows.
    private static isSymbolicLink(entry: yauzl.Entry) {
        return ((entry.externalFileAttributes >>> 16) & 0xF000) === 0xA000
    }
}
