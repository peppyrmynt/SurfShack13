const net = require('net');

const { sendJSON } = require('./ByondCommunication');
const { handleRequest } = require('./ByondHandlers');

function startByondServer(byondPort, io) {
    // Byond closes its side when a message is complete
    const ByondServer = net.createServer((stream) => {
        let jsonStr = '';
        stream.setEncoding('utf-8');
        stream.on('data', (data) => {
            jsonStr += data;
        });
        stream.on('error', (err) => {
            console.error('Byond connection error:', err);
        });
        stream.on('end', () => {
            try {
                const json = JSON.parse(jsonStr);
                // console.log('Received JSON:', json);
                handleRequest(json, byondPort, io);
            } catch (err) {
                console.log(jsonStr);
                console.error('Invalid JSON:', err);
                sendJSON({ error: 'invalid JSON', data: err }, byondPort)
            }
        });
    });
    // Only reachable from this machine. The system picks a free port, main.js tells it to byond
    ByondServer.listen(0, '127.0.0.1', () => {
        console.log(`listening for byond on 127.0.0.1:${ByondServer.address().port}`);
    });

    ByondServer.on('error', (err) => {
        console.error('Byond server error:', err);
    });
    return ByondServer;
}


module.exports = { startByondServer };
