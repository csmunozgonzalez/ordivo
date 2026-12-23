// Las herramientas de caras compilan AppPaths.swift, que nombra el almacén de API keys.
// No usan ninguna clave: estas versiones vacías evitan arrastrar el resto de la app.
protocol SecretStoring: AnyObject {}
final class KeychainSecretStore: SecretStoring { static let shared = KeychainSecretStore() }
final class MemorySecretStore: SecretStoring {}
