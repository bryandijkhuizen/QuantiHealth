import net from 'node:net';

// Test files run at the same time, each in its own process. Asking the system for a free port and
// closing it again let two files get the same one, so a test could talk to another test's server.
// Every process therefore has its own ten ports, below the range the system hands out by itself.
const first = 12000 + (process.pid % 2000) * 10;
let next = 0;

export async function availablePort() {
  for (let attempt = 0; attempt < 10; attempt += 1) {
    const port = first + (next++ % 10);
    if (await isFree(port)) return port;
  }
  throw new Error(`No free port in ${first}-${first + 9}`);
}

function isFree(port) {
  return new Promise((resolve) => {
    const socket = net.createServer();
    socket.once('error', () => resolve(false));
    socket.listen(port, () => socket.close(() => resolve(true)));
  });
}
