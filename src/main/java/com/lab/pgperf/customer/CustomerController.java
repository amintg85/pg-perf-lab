package com.lab.pgperf.customer;

import com.lab.pgperf.customer.CustomerDtos.*;
import org.springframework.format.annotation.DateTimeFormat;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.time.LocalDate;
import java.util.List;

@RestController
@RequestMapping("/api/customers")
public class CustomerController {

    private static final int MAX_PAGE_SIZE = 100;

    private final CustomerService service;

    public CustomerController(CustomerService service) {
        this.service = service;
    }

    @GetMapping("/{id}")
    public ResponseEntity<CustomerResponse> byId(@PathVariable long id) {
        return ResponseEntity.of(service.findById(id));
    }

    @GetMapping("/by-email")
    public ResponseEntity<CustomerResponse> byEmail(@RequestParam String email) {
        return ResponseEntity.of(service.findByEmail(email));
    }

    // Offset pagination: ?city=Berlin&status=ACTIVE&page=0&size=20
    @GetMapping("/search")
    public PageResponse search(@RequestParam String city,
                               @RequestParam(defaultValue = "ACTIVE") String status,
                               @RequestParam(defaultValue = "0") int page,
                               @RequestParam(defaultValue = "20") int size) {
        return service.search(city, status, Math.max(page, 0), clamp(size));
    }

    // Keyset pagination: first call without afterDate/afterId, then pass back nextAfterDate/nextAfterId
    @GetMapping("/feed")
    public FeedResponse feed(@RequestParam String city,
                             @RequestParam(defaultValue = "ACTIVE") String status,
                             @RequestParam(required = false) @DateTimeFormat(iso = DateTimeFormat.ISO.DATE) LocalDate afterDate,
                             @RequestParam(required = false) Long afterId,
                             @RequestParam(defaultValue = "20") int size) {
        return service.feed(city, status, afterDate, afterId, clamp(size));
    }

    @GetMapping("/stats/by-country")
    public List<CountryStatsResponse> statsByCountry(@RequestParam(defaultValue = "ACTIVE") String status) {
        return service.countryStats(status);
    }

    private static int clamp(int size) {
        return Math.min(Math.max(size, 1), MAX_PAGE_SIZE);
    }
}
