package com.lab.pgperf.customer;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.List;

/**
 * The JSON shapes the API returns. Keeping these separate from the entity means
 * we can change queries, indexes or entity mapping without changing the API contract.
 */
public final class CustomerDtos {

    private CustomerDtos() {
    }

    public record CustomerResponse(Long id, String email, String firstName, String lastName, String city,
                                   String country, String status, LocalDate signupDate, BigDecimal lifetimeValue) {
        static CustomerResponse from(Customer c) {
            return new CustomerResponse(c.getId(), c.getEmail(), c.getFirstName(), c.getLastName(), c.getCity(),
                    c.getCountry(), c.getStatus(), c.getSignupDate(), c.getLifetimeValue());
        }
    }

    public record PageResponse(List<CustomerResponse> content, int page, int size,
                               long totalElements, int totalPages) {
    }

    /** nextAfterDate/nextAfterId are null when there are no more rows. */
    public record FeedResponse(List<CustomerResponse> content, LocalDate nextAfterDate, Long nextAfterId) {
    }

    public record CountryStatsResponse(String country, long customers, BigDecimal avgLtv) {
    }
}
