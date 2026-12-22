import Darwin
import Foundation

/// Servidor de la API local (ver `LocalAPI`): un socket Unix dentro de la
/// carpeta de datos de SwitchBar.
///
/// Solo atiende a procesos del mismo usuario, con tres barreras: la carpeta
/// es 0700, el socket 0600 y cada conexión se comprueba con `getpeereid`.
/// Para cambiar algo, además, la firma de quien llama tiene que cumplir
/// `LocalAPITrust`.
/// Nunca borra lo que no sea suyo: si en su sitio hay otra cosa, o ya escucha
/// otro SwitchBar, no arranca. Un cliente que no lee sus respuestas no frena a
/// los demás: se le desconecta.
///
/// `@unchecked Sendable`: todo el estado mutable se toca solo desde `queue`.
public final class LocalAPIServer: @unchecked Sendable {
    public enum StartError: Error, Equatable {
        /// La ruta no cabe en una dirección Unix (104 bytes).
        case pathTooLong
        /// La carpeta no es del usuario o la pueden abrir otros.
        case insecureDirectory
        /// En el sitio del socket hay algo que no es un socket nuestro.
        case pathOccupied
        /// Otro SwitchBar ya atiende en ese socket.
        case alreadyRunning
        case system(Int32)
    }

    public let socketURL: URL
    private let directoryURL: URL
    private let dispatcher: LocalAPIDispatcher
    private let trust: LocalAPITrust
    private let queue = DispatchQueue(label: "com.mlopara.ClaudeSwitch.local-api")
    private var listener: DispatchSourceRead?
    private var clients: [UInt64: Client] = [:]
    private var lastClientID: UInt64 = 0
    /// Identidad del socket creado, para no borrar al parar uno que ya no
    /// sea el nuestro.
    private var boundFile: (device: dev_t, inode: ino_t)?

    static let maxClients = 16
    static let maxPendingOutput = 4 << 20

    public init(directoryURL: URL, handler: any LocalAPIHandling, trust: LocalAPITrust = .cetro) {
        self.directoryURL = directoryURL
        self.socketURL = directoryURL.appendingPathComponent(LocalAPI.socketName)
        self.dispatcher = LocalAPIDispatcher(handler: handler)
        self.trust = trust
    }

    public func start() throws {
        try queue.sync {
            guard listener == nil else { return }
            // El socket se prepara con otro nombre y aparece en su sitio ya
            // atendido: quien espere a verlo en la carpeta puede conectarse en
            // ese momento, sin encontrarse uno que aún no escucha.
            let path = socketURL.path
            let pending = path + ".new"
            var address = try Self.address(for: pending)
            do {
                try SecureFileIO.ensurePrivateDirectory(directoryURL)
            } catch {
                throw StartError.insecureDirectory
            }
            try Self.checkPrivateDirectory(directoryURL.path)
            try Self.removeStaleSocket(at: path, address: Self.address(for: path))
            try Self.removeStaleSocket(at: pending, address: address)

            let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
            guard descriptor >= 0 else { throw StartError.system(errno) }
            var listening = false
            defer { if !listening { close(descriptor) } }
            try Self.configure(descriptor)
            // Se pone aquí porque las conexiones lo heredan. En la de un
            // cliente que ya se ha ido el sistema no deja ponerlo, y
            // contestarle cerraría SwitchBar con un SIGPIPE.
            var on: Int32 = 1
            guard setsockopt(
                descriptor, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size)
            ) == 0 else { throw StartError.system(errno) }
            let bound = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            guard bound == 0 else { throw StartError.system(errno) }
            // El socket nace con los permisos del umask. Mientras se corrigen,
            // la carpeta 0700 ya impide llegar hasta él.
            var info = stat()
            guard chmod(pending, 0o600) == 0, listen(descriptor, 8) == 0, lstat(pending, &info) == 0,
                  renamex_np(pending, path, UInt32(RENAME_EXCL)) == 0 else {
                let failure = errno
                unlink(pending)
                throw failure == EEXIST ? StartError.alreadyRunning : StartError.system(failure)
            }
            boundFile = (info.st_dev, info.st_ino)

            let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
            source.setEventHandler { [weak self] in self?.acceptPending(on: descriptor) }
            source.setCancelHandler { close(descriptor) }
            listener = source
            listening = true
            source.resume()
            Diagnostics.localAPI.notice("Local API listening")
        }
    }

    /// Cierra las conexiones y borra el socket si sigue siendo el nuestro.
    public func stop() {
        queue.sync {
            guard let listener else { return }
            listener.cancel()
            self.listener = nil
            for client in Array(clients.values) { disconnect(client) }
            var info = stat()
            if let boundFile, lstat(socketURL.path, &info) == 0,
               info.st_dev == boundFile.device, info.st_ino == boundFile.inode {
                unlink(socketURL.path)
            }
            boundFile = nil
        }
    }

    /// Manda el aviso a quienes pidieron `watch`.
    public func broadcast(_ event: LocalAPIEvent) {
        let line = event.encoded()
        queue.async { [self] in
            for client in Array(clients.values) where client.watching {
                send(line, to: client)
            }
        }
    }

    // MARK: Conexiones

    /// `@unchecked Sendable` por lo mismo que el servidor: solo se toca desde
    /// `queue`, también en los manejadores de sus fuentes.
    private final class Client: @unchecked Sendable {
        let id: UInt64
        let descriptor: Int32
        /// El proceso que abrió la conexión.
        let peer: audit_token_t?
        var reader: DispatchSourceRead?
        var writer: DispatchSourceWrite?
        var input = Data()
        var output = Data()
        var watching = false
        /// Peticiones recibidas y aún sin contestar.
        var unanswered = 0
        /// Ya no va a pedir nada más, pero espera respuestas.
        var inputEnded = false
        /// Se cierra en cuanto salga lo que queda por mandar.
        var closing = false
        /// Fuentes vivas sobre el descriptor, y una más mientras
        /// `inputEnded`: se cierra cuando no queda ninguna.
        var liveSources = 0

        init(id: UInt64, descriptor: Int32, peer: audit_token_t?) {
            self.id = id
            self.descriptor = descriptor
            self.peer = peer
        }

        /// Dispatch no deja cerrar el descriptor mientras lo vigile una fuente.
        func sourceEnded() {
            liveSources -= 1
            if liveSources == 0 { close(descriptor) }
        }
    }

    private func acceptPending(on listening: Int32) {
        while true {
            let descriptor = accept(listening, nil, nil)
            guard descriptor >= 0 else { return }
            admit(descriptor)
        }
    }

    private func admit(_ descriptor: Int32) {
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(descriptor, &uid, &gid) == 0, uid == geteuid() else {
            Diagnostics.localAPI.error("Local API refused a connection from another user")
            close(descriptor)
            return
        }
        guard clients.count < Self.maxClients, (try? Self.configure(descriptor)) != nil else {
            close(descriptor)
            return
        }
        lastClientID += 1
        let client = Client(id: lastClientID, descriptor: descriptor, peer: LocalAPITrust.peer(of: descriptor))
        let reader = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        let id = client.id
        reader.setEventHandler { [weak self] in self?.readAvailable(from: id) }
        reader.setCancelHandler { [client] in client.sourceEnded() }
        client.reader = reader
        client.liveSources += 1
        clients[id] = client
        reader.resume()
    }

    private func readAvailable(from id: UInt64) {
        guard let client = clients[id] else { return }
        var buffer = [UInt8](repeating: 0, count: 16 << 10)
        while clients[id] != nil {
            let count = read(client.descriptor, &buffer, buffer.count)
            if count > 0 {
                // Tras rechazar una petición solo queda mandar la respuesta.
                guard !client.closing else { continue }
                client.input.append(buffer, count: count)
                takeLines(from: client)
            } else if count < 0, errno == EINTR {
                continue
            } else if count < 0, errno == EAGAIN {
                return
            } else if count == 0 {
                endInput(of: client)
                return
            } else {
                disconnect(client)
                return
            }
        }
    }

    /// El cliente ha cerrado, del todo o solo su mitad: `echo … | nc -U` lo
    /// hace nada más preguntar. Se le contesta lo pendiente y se acaba.
    private func endInput(of client: Client) {
        guard client.unanswered > 0, !client.closing else { return disconnect(client) }
        client.inputEnded = true
        client.liveSources += 1
        client.reader?.cancel()
        client.reader = nil
    }

    private func takeLines(from client: Client) {
        while !client.closing, let newline = client.input.firstIndex(of: 0x0A) {
            var line = Data(client.input[client.input.startIndex..<newline])
            client.input = Data(client.input[(newline + 1)...])
            if line.last == 0x0D { line.removeLast() }
            guard !line.isEmpty else { continue }
            guard line.count <= LocalAPI.maxRequestBytes else { return refuseOversized(client) }
            client.unanswered += 1
            answer(line, for: client.id, from: client.peer)
        }
        if client.input.count > LocalAPI.maxRequestBytes { refuseOversized(client) }
    }

    private func refuseOversized(_ client: Client) {
        client.input = Data()
        deliver(LocalAPIDispatcher.tooLarge(), to: client.id)
    }

    private func answer(_ line: Data, for id: UInt64, from peer: audit_token_t?) {
        let dispatcher = self.dispatcher
        let trust = self.trust
        Task { [weak self] in
            // La firma se mira al pedir un cambio, fuera de la cola de las conexiones.
            let reply = await dispatcher.reply(to: line, mayChange: { trust.allows(peer) })
            guard let self else { return }
            queue.async {
                self.clients[id]?.unanswered -= 1
                self.deliver(reply, to: id)
            }
        }
    }

    private func deliver(_ reply: LocalAPIDispatcher.Reply, to id: UInt64) {
        guard let client = clients[id], !client.closing else { return }
        if reply.startsWatching { client.watching = true }
        send(reply.line, to: client)
        let isDone = reply.closesConnection || (client.inputEnded && client.unanswered == 0)
        if isDone, clients[id] != nil {
            client.closing = true
            if client.output.isEmpty { disconnect(client) }
        }
    }

    private func send(_ line: Data, to client: Client) {
        guard clients[client.id] != nil, !client.closing else { return }
        client.output.append(line)
        guard client.output.count <= Self.maxPendingOutput else {
            Diagnostics.localAPI.error("Local API dropped a client that stopped reading")
            disconnect(client)
            return
        }
        flush(client)
    }

    private func flush(_ client: Client) {
        while !client.output.isEmpty {
            let written = client.output.withUnsafeBytes { write(client.descriptor, $0.baseAddress, $0.count) }
            if written > 0 {
                client.output.removeFirst(written)
            } else if written < 0, errno == EINTR {
                continue
            } else if written < 0, errno == EAGAIN {
                waitUntilWritable(client)
                return
            } else {
                disconnect(client)
                return
            }
        }
        // Con todo enviado, una fuente de escritura despertaría sin parar.
        client.writer?.cancel()
        client.writer = nil
        if client.closing { disconnect(client) }
    }

    private func waitUntilWritable(_ client: Client) {
        guard client.writer == nil else { return }
        let writer = DispatchSource.makeWriteSource(fileDescriptor: client.descriptor, queue: queue)
        let id = client.id
        writer.setEventHandler { [weak self] in
            guard let self, let client = clients[id] else { return }
            flush(client)
        }
        writer.setCancelHandler { [client] in client.sourceEnded() }
        client.writer = writer
        client.liveSources += 1
        writer.resume()
    }

    private func disconnect(_ client: Client) {
        guard clients.removeValue(forKey: client.id) != nil else { return }
        client.writer?.cancel()
        client.writer = nil
        client.reader?.cancel()
        client.reader = nil
        if client.inputEnded { client.sourceEnded() }
    }

    // MARK: Ayudas de bajo nivel

    private static func configure(_ descriptor: Int32) throws {
        let flags = fcntl(descriptor, F_GETFL)
        guard flags >= 0,
              fcntl(descriptor, F_SETFL, flags | O_NONBLOCK) == 0,
              fcntl(descriptor, F_SETFD, FD_CLOEXEC) == 0 else {
            throw StartError.system(errno)
        }
    }

    private static func checkPrivateDirectory(_ path: String) throws {
        var info = stat()
        guard lstat(path, &info) == 0,
              info.st_mode & S_IFMT == S_IFDIR,
              info.st_uid == geteuid(),
              info.st_mode & 0o077 == 0 else {
            throw StartError.insecureDirectory
        }
    }

    static func address(for path: String) throws -> sockaddr_un {
        var address = sockaddr_un()
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { throw StartError.pathTooLong }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    /// Un socket que quedó de una ejecución anterior se borra; uno en el que
    /// alguien escucha, o cualquier otra cosa en su sitio, no se toca.
    private static func removeStaleSocket(at path: String, address: sockaddr_un) throws {
        var info = stat()
        guard lstat(path, &info) == 0 else {
            if errno == ENOENT { return }
            throw StartError.system(errno)
        }
        guard info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == geteuid() else {
            throw StartError.pathOccupied
        }
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { throw StartError.system(errno) }
        defer { close(probe) }
        var target = address
        let connected = withUnsafePointer(to: &target) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(probe, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if connected == 0 { throw StartError.alreadyRunning }
        guard errno == ECONNREFUSED || errno == ENOENT else { throw StartError.system(errno) }
        guard unlink(path) == 0 || errno == ENOENT else { throw StartError.system(errno) }
    }
}
