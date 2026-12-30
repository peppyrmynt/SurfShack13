//! Node listens on a loopback port, and tells the game which one when it starts.
//! See `node/server/byond/ByondServer.js`.
//!
//! There is one connection per message, closing it tells node that the message is complete.

use std::{
    io::{self, Write},
    net::{Ipv4Addr, SocketAddr, TcpStream},
    time::Duration,
};

/// The game waits for us, so don't let it hang if node does.
const TIMEOUT: Duration = Duration::from_millis(100);

pub fn send(port: u16, message: &[u8]) -> io::Result<()> {
    let address = SocketAddr::from((Ipv4Addr::LOCALHOST, port));
    let mut connection = TcpStream::connect_timeout(&address, TIMEOUT)?;
    connection.set_write_timeout(Some(TIMEOUT))?;
    connection.write_all(message)
}
