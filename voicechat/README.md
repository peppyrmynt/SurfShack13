# voice chat byond

## general architecture

* [getUserMedia()](https://developer.mozilla.org/en-US/docs/Web/API/MediaDevices/getUserMedia) requires a [secure context](https://developer.mozilla.org/en-US/docs/Web/Security/Secure_Contexts). Pages on localhost count as one, so the page is sent to the player with `browse_rsc` and served by their own byond client, no certificates needed. The page then connects to node over plain http/websockets for signaling


![alt text](image.png)

## launching

Byond does not start node itself. **SSvoicechat** triggers the TGS custom event `Voicechat` (needs TGS 6.3.0 or newer), and TGS runs [Voicechat.sh](../tools/tgs_scripts/Voicechat.sh). The script runs node in the background, restarts it if it crashes, and stops once DreamDaemon is gone. Starting and stopping is entirely up to the script, byond only triggers the event.

* **existing TGS instances:** `.tgs.yml` is only used to set up new instances. Put `tools/tgs_scripts/Voicechat.sh` in `<instance>/Configuration/EventScripts/` yourself, and update it there when it changes. Uploading it through TGS makes it executable, if you copy it by hand you need to `chmod +x` it
* **logs:** `voicechat.log` in the `EventScripts` folder, or in the directory you ran the script from when starting by hand. The previous run is kept as `voicechat.log.old`. When TGS runs the script, errors from the script itself are in the TGS log
* **without TGS:** start it by hand on linux from the game directory. The game prints the exact command when it starts

    ```bash
    tools/tgs_scripts/Voicechat.sh . start <byond port> <node port> <DreamDaemon pid>
    ```

## testing

When node starts it tells the game, and the game answers with a ping. If `voicechat.log` contains `byond connected`, messages get through both ways. The **TGS Test Suite** workflow launches the game on a real TGS and checks for that line, then kills node and checks that it comes back. See [test_voicechat_tgs.sh](../tools/ci/test_voicechat_tgs.sh). It does not test browsers or audio.

## building

### linux

On TGS, [PreCompile.sh](../tools/tgs_scripts/PreCompile.sh) builds the library and installs the node dependencies on every deployment, so you only need the packages from step 1. To do it by hand, run these **from the project root**:

1. install **g++-multilib**, **make**, **npm** and **util-linux**

    ```bash
    sudo apt install g++-multilib make npm util-linux
    ```

2. build the **byondsocket.so** library, with the path to your byond install

    ```bash
    make -C voicechat/pipes/unix BYOND_PATH=/path/to/byond/bin
    ```

    * to talk to node from byond I use [unix sockets](https://en.wikipedia.org/wiki/Unix_domain_socket) and so we make a simple library to send stuff through an existing socket from byond.
    * the only thing stopping me from making this crossplatform, is that I couldnt figure out how to make socket DLL for windows.
3. install the **node dependencies**. Node handles signaling and TURN

    ```bash
    (cd voicechat/node && npm install)
    ```

4. verify it worked
    * to **test node**, run `node voicechat/node/server/main.js`. Don't do this while voicechat is running in the same directory, it takes over the socket
    * if it worked it should run but with a message about missing arguments, and stop by itself after about 10 seconds

        ```txt
        socket server listening on byond_node.sock
        Failed to send command: The "options" or "port" or "path" argument must be specified
        ```

    * to **verify the library** you can do `ldd voicechat/pipes/unix/byondsocket.so`
    and it should return something along the lines of (with **different numbers**)

        ```txt
        linux-gate.so.1 (0x111111)
        libgcc_s.so.1 => /lib/i386-linux-gnu/libgcc_s.so.1 (0123546)
        libc.so.6 => /lib/i386-linux-gnu/libc.so.6 (0x1234567)
        /lib/ld-linux.so.2 (0x42069)
        ```
