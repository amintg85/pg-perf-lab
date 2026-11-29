package com.lab.pgperf.customer;

import org.springframework.data.domain.Page;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.List;
import java.util.Optional;

public interface CustomerRepository extends JpaRepository<Customer, Long> {

    // SELECT ... WHERE email = ?
    Optional<Customer> findByEmail(String email);

    // SELECT ... WHERE city = ? AND status = ? ORDER BY signup_date DESC, id DESC LIMIT ? OFFSET ?
    // Returning Page<> makes Spring Data run a second query: SELECT count(*) ... WHERE city = ? AND status = ?
    Page<Customer> findByCityAndStatusOrderBySignupDateDescIdDesc(String city, String status, Pageable pageable);

    // Keyset pagination: continue after the last (signupDate, id) the client saw. No OFFSET, no COUNT.
    @Query(value = """
            SELECT * FROM customers
            WHERE city = :city AND status = :status
              AND (signup_date, id) < (:afterDate, :afterId)
            ORDER BY signup_date DESC, id DESC
            LIMIT :size
            """, nativeQuery = true)
    List<Customer> findFeedPage(@Param("city") String city,
                                @Param("status") String status,
                                @Param("afterDate") LocalDate afterDate,
                                @Param("afterId") long afterId,
                                @Param("size") int size);

    interface CountryStats {
        String getCountry();
        long getCustomers();
        BigDecimal getAvgLtv();
    }

    @Query(value = """
            SELECT country, count(*) AS customers, round(avg(lifetime_value), 2) AS avgLtv
            FROM customers
            WHERE status = :status
            GROUP BY country
            ORDER BY country
            """, nativeQuery = true)
    List<CountryStats> countryStats(@Param("status") String status);
}
