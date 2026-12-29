// Logins for coturn, the TURN relay. They expire, and coturn checks them with a secret that it shares with us:
// https://datatracker.ietf.org/doc/html/draft-uberti-behave-turn-rest-00
//
// It only checks them when a connection is opened, so calls can last longer than their login.
const { createHmac } = require('crypto');

const LIFETIME = 30; // seconds, browsers use a login right after they get it

let port = null;
let secret = null;

/** Without this there is no relay, and createLogin returns undefined */
function startTurn(turnPort, sharedSecret) {
    port = turnPort;
    secret = sharedSecret;
    console.log(`handing out logins for the TURN relay on port ${port}`);
}

/** Returns what a browser needs to open connections to the relay */
function createLogin(userCode) {
    if (!port) return undefined;
    const username = `${Math.floor(Date.now() / 1000) + LIFETIME}:${userCode}`;
    const credential = createHmac('sha1', secret).update(username).digest('base64');
    return { port, username, credential };
}

module.exports = { startTurn, createLogin };
