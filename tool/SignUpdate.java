import java.nio.file.Path;
import java.security.KeyStore;
import java.security.PrivateKey;
import java.security.Signature;
import java.util.Base64;

// Sign only the generated update manifest, using the original APK identity.
class SignUpdate {
    public static void main(String[] args) throws Exception {
        var file = Path.of("android/app/findabus-release.keystore");
        char[] password = "android".toCharArray();
        var store = KeyStore.getInstance(file.toFile(), password);
        var signed = Signature.getInstance("SHA256withRSA");
        signed.initSign((PrivateKey) store.getKey("androiddebugkey", password));
        var data = System.in.readAllBytes();
        signed.update(data);
        var bytes = signed.sign();
        signed.initVerify(store.getCertificate("androiddebugkey"));
        signed.update(data);
        if (!signed.verify(bytes)) throw new IllegalStateException("Invalid update signature");
        System.out.print(Base64.getEncoder().encodeToString(bytes));
    }
}
