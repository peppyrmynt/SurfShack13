const { sessionIdToUserCode, userCodeToSocketId, socketIdToUserCode} = require('../state');
const { sendJSON } = require('../byond/ByondCommunication');
const { createLogin } = require('../turn');
function createConnectionHandler(byondPort, io) {
    return function handleConnection(socket) {
        console.log('A user connected:', socket.id);

        const on = (event, handler) => socket.on(event, (data, reply) => {
            try {
                handler(data ?? {}, reply);
            } catch (err) {
                console.error(`Error handling ${event} from ${socket.id}:`, err);
            }
        });

        const authTimer = setTimeout(() => {
            if (!socketIdToUserCode.get(socket.id)) {
                console.log(`Unauthenticated socket ${socket.id} timed out, disconnecting`);
                socket.emit('update', { type: 'update', data: 'Disconnected: Authentication timeout' });
                socket.disconnect()
            }
        }, 5000);
        on('join', (data) => {
            const sessionId = data.sessionId;
            const userCode = sessionIdToUserCode.get(sessionId);
            if (userCode) {
                // Clear the timer on successful auth
                clearTimeout(authTimer);
                // Avoid re-associating if already set (edge case for multiple 'join' emits)
                if (!socket.userCode) {
                    userCodeToSocketId.set(userCode, socket.id);
                    socketIdToUserCode.set(socket.id, userCode);
                    sessionIdToUserCode.delete(sessionId);
                    socket.userCode = userCode;
                    console.log(`Associated userCode ${userCode} with socket ${socket.id}`);
                    socket.emit('update', { type: 'status', data: 'Connected successfully' });
                    // sendJSON({ 'registered': userCode }, byondPort);
                }
            } else {
                console.log('Invalid sessionId', sessionId);
                socket.emit('update', { type: 'status', data: 'This link is invalid or was already used. Join again from the game, as you need a new link each time.' });
                socket.disconnect();
            }
        });
        on('mic_access_granted', () => {
            const userCode = socketIdToUserCode.get(socket.id);
            if(userCode) sendJSON({ 'confirmed': userCode }, byondPort);
        })
        on('disconnect_page', () => {
            const userCode = socketIdToUserCode.get(socket.id);
            if (userCode) {
                sendJSON({disconnect: userCode}, byondPort);
                userCodeToSocketId.delete(userCode);
                socketIdToUserCode.delete(socket.id)
                console.log(`Removed userCode ${userCode} on disconnect`);
            }
            socket.emit('update', { type: 'status', data: 'Disconnecting...'});
            socket.disconnect();
            console.log('User disconnected:', socket.id);
        });

        on('offer', (data) => {
            const { to, offer } = data;
            const targetSocketId = userCodeToSocketId.get(to);
            const socket_sending = io.sockets.sockets.get(targetSocketId)
            if (targetSocketId && socket_sending) {
                socket_sending.emit('offer', { from: socket.userCode, offer });
            }
        });

        on('answer', (data) => {
            const { to, answer } = data;
            const targetSocketId = userCodeToSocketId.get(to);
            const socket_sending = io.sockets.sockets.get(targetSocketId)
            if (targetSocketId && socket_sending) {
                socket_sending.emit('answer', { from: socket.userCode, answer });
            }
        });

        on('ice-candidate', (data) => {
            const { to, candidate } = data;
            const targetSocketId = userCodeToSocketId.get(to);
            const socket_sending = io.sockets.sockets.get(targetSocketId)
            if (targetSocketId && socket_sending) {
                socket_sending.emit('ice-candidate', { from: socket.userCode, candidate });
            }
        });
        // The browser asks for these to test the relay, the ones for connections come with 'loc'
        on('turn_login', (data, reply) => {
            if (socket.userCode) reply(createLogin(socket.userCode));
        });
        on('ice_failed', (event) => {
            const userCode = socketIdToUserCode.get(socket.id);
            console.log('peer connection failed', { userCode, peer: event.peer, reason: event.reason });
            if(userCode) sendJSON({ 'ice_failed': userCode}, byondPort);
        }),
        on('voice_activity', (data) => {
            const userCode = socketIdToUserCode.get(socket.id); //ack
            sendJSON({voice_activity: userCode, active: data['active']}, byondPort)
        });
    };
}

module.exports = { createConnectionHandler };
