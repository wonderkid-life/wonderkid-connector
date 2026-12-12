import path from 'node:path';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { startConnector, openExternal } from './src/connector/host.mjs';

export async function main(args = process.argv.slice(2)) {
  const value = key => { const index = args.indexOf(key); return index < 0 ? undefined : args[index + 1]; };
  const connector = await startConnector({ projectRoot: fileURLToPath(new URL('./', import.meta.url)), root: value('--data-dir'), allowLoopback: args.includes('--allow-loopback') });
  if (value('--uri')) await connector.openUri(value('--uri'));
  if (args.includes('--open')) await openExternal(connector.uiUrl);
  process.once('SIGINT', () => connector.stop()); process.once('SIGTERM', () => connector.stop());
  await connector.closed;
}
if (process.argv[1] && import.meta.url === pathToFileURL(path.resolve(process.argv[1])).href) main().catch(error => { console.error(`[Connector] ${error.code ?? 'ERROR'}: ${error.message}`); process.exitCode = 1; });
