const { execSync } = require('child_process');
const minimist = require('minimist');
const { once } = require('events');
const { startWebSocketServer, disconnectAllClients } = require('./client/websocketServer.js');
const { startByondServer } = require('./byond/ByondServer.js');
const { sendByondTopic } = require('./byond/ByondCommunication.js');
const { startTurn } = require('./turn.js');
const argv = minimist(process.argv.slice(2));
const byondPort = argv['byond-port']
const nodePort = argv['node-port']
const byondPID = argv['byond-pid']

let shuttingDown = false;

// Must exit with code 0, Voicechat.sh restarts us on anything else
const shutdown_function = () => {
    if (shuttingDown) return;
    shuttingDown = true;
    disconnectAllClients(io);
    io.close(() => {
        httpserver.close(() => {
            ByondServer.close(() => {
                console.log('shutdown_function called');
                setTimeout(() => {
                    process.exit(0);
                }, 2000);
            });
        });
    });
};
;

function isParentRunning() {
    if (process.platform === 'win32') {
        try {
            const output = execSync(`tasklist /FI "PID eq ${byondPID}"`).toString();
            return output.includes(byondPID.toString());
        } catch (e) {
            return false;
        }
    } else {
        try {
            process.kill(byondPID, 0);
            return true;
        } catch (e) {
            return false;
        }
    }
}

function monitorParentProcess(shutdown_function) {
    setInterval(() => {
        if (!isParentRunning()) {
            console.log('Parent process terminated, shutting down Node.js server');
            shutdown_function();

        }
    }, 10000); // 10 seconds
}


monitorParentProcess(shutdown_function);

// Voicechat.sh only passes this if coturn is installed
if (argv['turn-port']) startTurn(argv['turn-port'], process.env.TURN_SECRET);

// Start servers
const { io, httpserver } = startWebSocketServer(byondPort, nodePort);
const ByondServer = startByondServer(byondPort, io);

// Tell byond once both servers accept connections, and where to send its messages.
// If any of this fails it throws and we exit with an error, so Voicechat.sh tries again.
Promise.all([once(httpserver, 'listening'), once(ByondServer, 'listening')])
    .then(() => sendByondTopic('127.0.0.1', byondPort, JSON.stringify({ node_started: ByondServer.address().port })));


process.on('SIGTERM', () => shutdown_function())
process.on('SIGINT', () => shutdown_function())
