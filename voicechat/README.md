# voice chat byond

## general architecture

* [getUserMedia()](https://developer.mozilla.org/en-US/docs/Web/API/MediaDevices/getUserMedia) requires a [secure context](https://developer.mozilla.org/en-US/docs/Web/Security/Secure_Contexts). Pages on localhost count as one, so the page is sent to the player with `browse_rsc` and served by their own byond client, no certificates needed. The page then connects to node over plain http/websockets for signaling


![alt text](image.png)

## launching

Byond does not start node itself. **SSvoicechat** triggers the TGS custom event `Voicechat` (needs TGS 6.3.0 or newer), and TGS runs [Voicechat.sh](../tools/tgs_scripts/Voicechat.sh). The script runs node and [coturn](#turn-relay-coturn) in the background, restarts them if they crash, and stops once DreamDaemon is gone. Starting and stopping is entirely up to the script, byond only triggers the event.

* **existing TGS instances:** `.tgs.yml` is only used to set up new instances. Put `tools/tgs_scripts/Voicechat.sh` in `<instance>/Configuration/EventScripts/` yourself, and update it there when it changes. Uploading it through TGS makes it executable, if you copy it by hand you need to `chmod +x` it
* **logs:** `voicechat.log` in the `EventScripts` folder, or in the directory you ran the script from when starting by hand. The previous run is kept as `voicechat.log.old`. When TGS runs the script, errors from the script itself are in the TGS log
* **without TGS:** start it by hand on linux from the game directory. The game prints the exact command when it starts

    ```bash
    tools/tgs_scripts/Voicechat.sh . start <byond port> <node port> <DreamDaemon pid> <turn port> <public ip>
    ```

## testing

When node starts it tells the game, and the game answers with a ping. If `voicechat.log` contains `byond connected`, messages get through both ways. The **TGS Test Suite** workflow launches the game on a real TGS and checks for that line, then kills node and checks that it comes back. See [test_voicechat_tgs.sh](../tools/ci/test_voicechat_tgs.sh). It does not test browsers or audio.

### test players

The admin verb **Add Voicechat Test Players** (needs the debug permission) spawns up to 6 mobs around you and opens a page that runs them. Press start on the page, and they beep over voicechat. Join normally in another window to hear them, and walk around to check proximity. They follow the same rules as real players, so you can also mute, kill or move them. **Remove Voicechat Test Players** deletes them, closing their page does not.

### connection problems

The voicechat page has a **connection diagnostics** section, which opens by itself when something fails. It shows the connection to every player in range (direct or relay, ping, packets) and has tests for the microphone, the voicechat port and UDP. **copy report** gives players something to send you, without IP addresses. Failed player connections are also written to `voicechat.log`.

Browsers don't tell pages why a connection failed, so blocked ports are detected by getting no answer. That can't tell apart a firewall on the player's side, one on the server's side and a wrong address.

## TURN relay (coturn)

Players who can't connect to each other directly are relayed by [coturn](https://github.com/coturn/coturn). [Voicechat.sh](../tools/tgs_scripts/Voicechat.sh) starts and stops it together with node, using [turnserver.conf](turnserver.conf). Without coturn voicechat still works, but those players won't hear each other.

* **installing:** on TGS, [InstallDeps.sh](../tools/tgs_scripts/InstallDeps.sh) does it if it can. To do it by hand:

    ```bash
    sudo apt-get install -y coturn && sudo systemctl disable --now coturn
    ```

    Keep the service of the package disabled. It uses the same port, and until it is configured anyone can send traffic through it
* **ports:** open 3478 (UDP and TCP, `port_voicechat_turn` in `config/voicechat.txt`) and UDP 49152-65535
* **NAT:** the game passes its public address to the script, so this needs no setup besides forwarding the ports
* **logs:** `voicechat_turn.log`, next to `voicechat.log`. It contains the IP addresses of players

### logins

Only browsers that joined from the game get a login, and there is no password to configure. Voicechat.sh makes a new secret on every start and gives it to node and coturn. Node signs logins with it that expire after 30 seconds, see [turn.js](node/server/turn.js). coturn only checks them when a connection is opened, so calls can last longer.

### testing it

* tick **only connect through the TURN relay** on the test players page before pressing start. Peers should then say `relay`
* **run tests** checks the relay over UDP and TCP, once you are connected
* the TGS Test Suite relays messages through coturn, and checks that an expired login is refused

## web files

| file in `node/public` | what it does |
|---|---|
| `voice_connection.js` | `VoiceConnection`, talks to the server and to other players. Knows nothing about the page |
| `diagnostics.js` | explains failures, runs the tests, and the panel that shows them |
| `voicechat.html`, `voicechat.js` | the page of players: microphone, volume, mute and settings |
| `voice_detector.js` | an `AudioWorklet` that measures the microphone volume, so talking is also noticed while the tab is hidden |
| `voicechat_test.html`, `voicechat_test.js` | the page of the test players |

Files are sent to players with `browse_rsc`, so new ones also have to be added in `open_vc`.

## building

### linux

On TGS, [PreCompile.sh](../tools/tgs_scripts/PreCompile.sh) builds the library and installs the node dependencies on every deployment, so you only need the packages from step 1. To do it by hand, run these **from the project root**:

1. install **gcc-multilib**, **npm** and **util-linux**, and [rust](https://rustup.rs) with the 32-bit target, because byond is 32-bit

    ```bash
    sudo apt install gcc-multilib npm util-linux
    rustup target add i686-unknown-linux-gnu
    ```

2. build the [byondsocket](byondsocket) library, and put it next to **librust_g.so**

    ```bash
    (cd voicechat/byondsocket && cargo build --locked --release --target=i686-unknown-linux-gnu)
    cp voicechat/byondsocket/target/i686-unknown-linux-gnu/release/libbyondsocket.so .
    ```

    * byondsocket sends messages from byond to node, over TCP on 127.0.0.1. Node picks a free port and tells the game when it starts, so there is nothing to configure and no port to open. Its functions are exported the same way as those of [rust-g](https://github.com/tgstation/rust-g)
3. install the **node dependencies**. Node only handles signaling

    ```bash
    (cd voicechat/node && npm install)
    ```

4. verify it worked
    * to **test node**, run `node voicechat/node/server/main.js`
    * if it worked it should print this line with another port, and then stop with an error, because it was not told the port of the game

        ```txt
        listening for byond on 127.0.0.1:12345
        ```

    * to **verify the library** you can do `ldd libbyondsocket.so`
    and it should return something along the lines of (with **different numbers**)

        ```txt
        linux-gate.so.1 (0x111111)
        libgcc_s.so.1 => /lib/i386-linux-gnu/libgcc_s.so.1 (0123546)
        libc.so.6 => /lib/i386-linux-gnu/libc.so.6 (0x1234567)
        /lib/ld-linux.so.2 (0x42069)
        ```

### windows
**this is vibecoded untested documentation, treat it with the same level of trust as the word of a schizophrenic**
[Voicechat.sh](../tools/tgs_scripts/Voicechat.sh) only runs on linux, so this is just for development.

1. install [rust](https://rustup.rs) with its Visual Studio build tools, and [node](https://nodejs.org)
2. build the library, and put it next to **rust_g.dll**

    ```bat
    rustup target add i686-pc-windows-msvc
    cd voicechat\byondsocket
    cargo build --locked --release --target=i686-pc-windows-msvc
    copy target\i686-pc-windows-msvc\release\byondsocket.dll ..\..
    ```

3. run `npm install` in `voicechat\node`
4. start the game, then run node from the project root. The game prints the byond port, node port and DreamDaemon pid to use, in this order, after `start`

    ```bat
    node voicechat/node/server/main.js --byond-port=<byond port> --node-port=<node port> --byond-pid=<DreamDaemon pid>
    ```
