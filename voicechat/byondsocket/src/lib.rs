//! Called by SSvoicechat through `call_ext`, to send messages to the voicechat node server.

#[macro_use]
mod byond;
mod socket;

// Returns its argument, so the game can check that the library loads and works.
byond_fn!(fn echo(text) {
    text
});

// Sends one message to node. Returns nothing if that worked, otherwise the error.
byond_fn!(fn send_json(port, json) {
    match port.parse() {
        Ok(port) => match socket::send(port, json.as_bytes()) {
            Ok(()) => String::new(),
            Err(error) => error.to_string(),
        },
        Err(_) => format!("invalid port '{port}'"),
    }
});
