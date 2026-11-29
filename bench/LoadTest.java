import java.io.IOException;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.file.*;
import java.time.Duration;
import java.time.LocalDateTime;
import java.time.format.DateTimeFormatter;
import java.util.*;
import java.util.concurrent.ThreadLocalRandom;
import java.util.concurrent.atomic.AtomicLong;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Tiny closed-loop HTTP load tester. No dependencies -- run it directly with Java 21:
 *
 *   java bench/LoadTest.java --label baseline-email --concurrency 20 --duration 30 \
 *        --url 'http://localhost:8081/api/customers/by-email?email=user{rand:1:1000000}@example.com'
 *
 * Each of the N workers sends a request, waits for the answer, then immediately sends the next.
 * URL placeholders:  {rand:MIN:MAX}  random integer   |   {pick:a,b,c}  random choice
 * Results are printed and appended to results/load-tests.csv.
 */
public class LoadTest {

    private static final Pattern RAND = Pattern.compile("\\{rand:(\\d+):(\\d+)}");
    private static final Pattern PICK = Pattern.compile("\\{pick:([^}]*)}");

    public static void main(String[] args) throws Exception {
        Map<String, String> opt = parseArgs(args);
        String url = Objects.requireNonNull(opt.get("url"), "--url is required");
        String label = opt.getOrDefault("label", "run");
        int concurrency = Integer.parseInt(opt.getOrDefault("concurrency", "20"));
        int durationSec = Integer.parseInt(opt.getOrDefault("duration", "30"));
        int warmupSec = Integer.parseInt(opt.getOrDefault("warmup", "5"));

        HttpClient client = HttpClient.newBuilder()
                .version(HttpClient.Version.HTTP_1_1)
                .connectTimeout(Duration.ofSeconds(5))
                .build();

        long startNs = System.nanoTime();
        long measureFromNs = startNs + warmupSec * 1_000_000_000L;
        long endNs = measureFromNs + durationSec * 1_000_000_000L;

        AtomicLong errors = new AtomicLong();
        Map<Integer, AtomicLong> statusCounts = Collections.synchronizedMap(new TreeMap<>());
        long[][] perWorker = new long[concurrency][];
        int[] perWorkerCount = new int[concurrency];

        System.out.printf("Running '%s': %d workers, %ds warm-up + %ds measured%n  %s%n",
                label, concurrency, warmupSec, durationSec, url);

        Thread[] workers = new Thread[concurrency];
        for (int w = 0; w < concurrency; w++) {
            final int id = w;
            workers[w] = Thread.ofPlatform().start(() -> {
                long[] lat = new long[1 << 14];
                int n = 0;
                while (true) {
                    long t0 = System.nanoTime();
                    if (t0 >= endNs) break;
                    int status;
                    try {
                        HttpRequest req = HttpRequest.newBuilder(URI.create(expand(url)))
                                .timeout(Duration.ofSeconds(30)).GET().build();
                        status = client.send(req, HttpResponse.BodyHandlers.discarding()).statusCode();
                    } catch (IOException | InterruptedException e) {
                        status = -1;
                    }
                    long t1 = System.nanoTime();
                    if (t0 < measureFromNs) continue;          // ignore warm-up requests
                    statusCounts.computeIfAbsent(status, k -> new AtomicLong()).incrementAndGet();
                    if (status != 200 && status != 404) errors.incrementAndGet();
                    if (n == lat.length) lat = Arrays.copyOf(lat, n * 2);
                    lat[n++] = t1 - t0;
                }
                perWorker[id] = lat;
                perWorkerCount[id] = n;
            });
        }
        for (Thread t : workers) t.join();

        int total = Arrays.stream(perWorkerCount).sum();
        long[] all = new long[total];
        int pos = 0;
        for (int w = 0; w < concurrency; w++) {
            System.arraycopy(perWorker[w], 0, all, pos, perWorkerCount[w]);
            pos += perWorkerCount[w];
        }
        Arrays.sort(all);

        double rps = total / (double) durationSec;
        double p50 = ms(pct(all, 50)), p95 = ms(pct(all, 95)), p99 = ms(pct(all, 99));
        double max = total == 0 ? 0 : ms(all[total - 1]);
        double mean = total == 0 ? 0 : ms((long) Arrays.stream(all).average().orElse(0));

        System.out.println("------------------------------------------------");
        System.out.printf("requests      %,d   (errors: %d, status codes: %s)%n", total, errors.get(), statusCounts);
        System.out.printf("throughput    %.1f req/s%n", rps);
        System.out.printf("latency  mean %.2f ms | p50 %.2f | p95 %.2f | p99 %.2f | max %.2f%n", mean, p50, p95, p99, max);
        System.out.println("------------------------------------------------");

        Path csv = Path.of("results", "load-tests.csv");
        Files.createDirectories(csv.getParent());
        if (!Files.exists(csv)) {
            Files.writeString(csv, "timestamp,label,concurrency,duration_s,requests,errors,rps,mean_ms,p50_ms,p95_ms,p99_ms,max_ms,url\n");
        }
        String row = String.format(Locale.ROOT, "%s,%s,%d,%d,%d,%d,%.1f,%.2f,%.2f,%.2f,%.2f,%.2f,\"%s\"%n",
                LocalDateTime.now().format(DateTimeFormatter.ISO_LOCAL_DATE_TIME), label, concurrency, durationSec,
                total, errors.get(), rps, mean, p50, p95, p99, max, url);
        Files.writeString(csv, row, StandardOpenOption.APPEND);
        System.out.println("appended to " + csv);
    }

    /** Nearest-rank percentile: the value below which p% of requests fall. */
    private static long pct(long[] sorted, double p) {
        if (sorted.length == 0) return 0;
        int idx = (int) Math.ceil(p / 100.0 * sorted.length) - 1;
        return sorted[Math.max(0, Math.min(idx, sorted.length - 1))];
    }

    private static double ms(long nanos) {
        return nanos / 1_000_000.0;
    }

    private static String expand(String template) {
        ThreadLocalRandom r = ThreadLocalRandom.current();
        Matcher m = RAND.matcher(template);
        StringBuilder sb = new StringBuilder();
        while (m.find()) {
            long lo = Long.parseLong(m.group(1)), hi = Long.parseLong(m.group(2));
            m.appendReplacement(sb, Long.toString(r.nextLong(lo, hi + 1)));
        }
        m.appendTail(sb);
        m = PICK.matcher(sb.toString());
        sb = new StringBuilder();
        while (m.find()) {
            String[] choices = m.group(1).split(",");
            m.appendReplacement(sb, Matcher.quoteReplacement(choices[r.nextInt(choices.length)]));
        }
        m.appendTail(sb);
        return sb.toString();
    }

    private static Map<String, String> parseArgs(String[] args) {
        Map<String, String> m = new HashMap<>();
        for (int i = 0; i + 1 < args.length; i += 2) {
            if (!args[i].startsWith("--")) throw new IllegalArgumentException("Expected --option, got " + args[i]);
            m.put(args[i].substring(2), args[i + 1]);
        }
        return m;
    }
}
