package com.lab.pgperf.customer;

import com.lab.pgperf.customer.CustomerDtos.*;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageRequest;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.LocalDate;
import java.util.List;
import java.util.Optional;

@Service
@Transactional(readOnly = true)   // read-only: Hibernate skips dirty checking, driver can route to replicas
public class CustomerService {

    private static final LocalDate FEED_START_DATE = LocalDate.of(9999, 12, 31);

    private final CustomerRepository repository;

    public CustomerService(CustomerRepository repository) {
        this.repository = repository;
    }

    public Optional<CustomerResponse> findById(long id) {
        return repository.findById(id).map(CustomerResponse::from);
    }

    public Optional<CustomerResponse> findByEmail(String email) {
        return repository.findByEmail(email).map(CustomerResponse::from);
    }

    public PageResponse search(String city, String status, int page, int size) {
        Page<Customer> result = repository.findByCityAndStatusOrderBySignupDateDescIdDesc(
                city, status, PageRequest.of(page, size));
        return new PageResponse(result.map(CustomerResponse::from).getContent(),
                result.getNumber(), result.getSize(), result.getTotalElements(), result.getTotalPages());
    }

    public FeedResponse feed(String city, String status, LocalDate afterDate, Long afterId, int size) {
        LocalDate date = afterDate != null ? afterDate : FEED_START_DATE;
        long id = afterId != null ? afterId : Long.MAX_VALUE;
        List<CustomerResponse> rows = repository.findFeedPage(city, status, date, id, size)
                .stream().map(CustomerResponse::from).toList();
        if (rows.size() < size) {
            return new FeedResponse(rows, null, null);
        }
        CustomerResponse last = rows.get(rows.size() - 1);
        return new FeedResponse(rows, last.signupDate(), last.id());
    }

    public List<CountryStatsResponse> countryStats(String status) {
        return repository.countryStats(status).stream()
                .map(s -> new CountryStatsResponse(s.getCountry(), s.getCustomers(), s.getAvgLtv()))
                .toList();
    }
}
